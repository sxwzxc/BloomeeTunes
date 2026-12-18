import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' show max;

import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'stem_model.dart';
import 'stem_models.dart';
import 'stem_platform_policy.dart';
import 'stem_store.dart';

enum StemBenchmarkMode {
  cpu1('cpu', 1),
  cpu2('cpu', 2),
  cpu4('cpu', 4),
  cpu6('cpu', 6),
  cpu8('cpu', 8),
  xnnpack1('xnnpack', 1),
  xnnpack2('xnnpack', 2),
  xnnpack4('xnnpack', 4),
  webGpu('webgpu', 2),
  qnnGpu('qnnGpu', 2),
  qnnHtp('qnnHtp', 2),
  coreMlAll('coremlAll', 2),
  coreMlGpu('coremlGpu', 2),
  coreMlAne('coremlAne', 2);

  final String backend;
  final int threads;
  const StemBenchmarkMode(this.backend, this.threads);

  bool get isCpu => backend == 'cpu';
  bool get isQnn => this == qnnGpu || this == qnnHtp;

  static List<StemBenchmarkMode> forPlatform({
    required bool ios,
    Set<StemBenchmarkMode> qnn = const {},
  }) =>
      [
        cpu1,
        cpu2,
        cpu4,
        cpu6,
        cpu8,
        if (ios) ...[
          coreMlAll,
          coreMlGpu,
          coreMlAne
        ] else ...[
          xnnpack1,
          xnnpack2,
          xnnpack4,
          webGpu,
          for (final mode in [qnnGpu, qnnHtp])
            if (qnn.contains(mode)) mode,
        ],
      ];
}

typedef StemBenchmarkProgress = ({
  StemBenchmarkMode? mode,
  int pass,
  StemPhase phase,
  double? fraction,
});

class StemBenchmarkFailure implements Exception {
  final String code;
  const StemBenchmarkFailure(this.code);
}

abstract interface class StemBenchmarkRunner {
  Future<void> benchmark({
    required String jobId,
    required File input,
    required File model,
    required Directory work,
    required StemBenchmarkMode mode,
    required int passes,
    required StemProgress progress,
    required void Function(Map<String, Object?>) sample,
  });
}

class StemBenchmarkResult {
  final StemBenchmarkMode mode;
  final String status;
  final Map<String, Object?> _data;

  StemBenchmarkResult(this.mode, this.status, Map<String, Object?> data)
      : _data = Map.unmodifiable(data);

  List<Map<String, Object?>> get samples =>
      _data['samples'] as List<Map<String, Object?>>;

  Map<String, Object?> toJson() => {
        'mode': mode.name,
        'requestedBackend': mode.backend,
        'requestedThreads': mode.threads,
        'backendOptions': {
          'ortInterThreads': 1,
          'ortIntraThreads': mode.backend == 'xnnpack' ? 1 : mode.threads,
          if (mode.backend == 'xnnpack') 'xnnpackThreads': mode.threads,
          if (mode == StemBenchmarkMode.webGpu) 'dawnBackend': 'Vulkan',
          if (mode.isQnn) ...{
            'qnnPluginVersion': '2.9.0',
            'qnnRuntimeVersion': '2.53.0',
            'qnnBackend': mode == StemBenchmarkMode.qnnGpu ? 'gpu' : 'htp',
            'staticInputBatch': 1,
            if (mode == StemBenchmarkMode.qnnHtp)
              'qnnHtpPerformanceMode': 'balanced',
          },
          if (mode.backend.startsWith('coreml')) ...{
            'coreMlModelFormat': 'MLProgram',
            'staticInputBatch': 1,
            'coreMlComputeUnits': switch (mode) {
              StemBenchmarkMode.coreMlGpu => 'CPUAndGPU',
              StemBenchmarkMode.coreMlAne => 'CPUAndNeuralEngine',
              _ => 'ALL',
            },
          },
        },
        'status': status,
        ..._data,
      };
}

class StemBenchmarkReport {
  final String status;
  final List<StemBenchmarkResult> results;
  final Map<String, Object?> _details;

  StemBenchmarkReport(this.status, List<StemBenchmarkResult> results,
      Map<String, Object?> details)
      : results = List.unmodifiable(results),
        _details = Map.unmodifiable(details);

  String toJson() => const JsonEncoder.withIndent('  ').convert({
        'schemaVersion': 1,
        'status': status,
        ..._details,
        'results': results.map((result) => result.toJson()).toList(),
      });
}

class StemBenchmarkSession {
  final String id;
  final token = StemCancellation();
  final done = Completer<void>();
  StemIssue? stoppedBy;

  StemBenchmarkSession(this.id);
}

/// Measures the regular DSP and FLAC pipeline in disposable work directories.
/// No result is committed or reused as playback audio.
final class StemBenchmark {
  static const _channel = MethodChannel('ls.bloomee/stem_benchmark');
  final StemSourceAccess sources;
  final StemModel model;
  final StemStore store;
  final StemRunner runner;
  final StemBenchmarkRunner benchmarkRunner;
  final StemPlatformPolicy? policy;

  const StemBenchmark({
    required this.sources,
    required this.model,
    required this.store,
    required this.runner,
    required this.benchmarkRunner,
    required this.policy,
  });

  static Future<Set<StemBenchmarkMode>> qnnModes() async {
    if (!Platform.isAndroid) return const {};
    try {
      final platformModes =
          await _channel.invokeListMethod<String>('qnnBackends') ?? [];
      return {
        for (final mode in StemBenchmarkMode.values)
          if (mode.isQnn && platformModes.contains(mode.backend)) mode
      };
    } on PlatformException {
      return const {};
    } on MissingPluginException {
      return const {};
    }
  }

  Future<StemBenchmarkReport> run(
    StemBenchmarkSession session,
    Track track,
    List<StemBenchmarkMode> modes,
    int passes,
    void Function(StemBenchmarkProgress) progress,
    bool Function() isPlaying,
    Future<void> Function(StemIssue) stop,
  ) async {
    final token = session.token;
    final id = session.id;
    final suiteTime = Stopwatch()..start();
    final results = <StemBenchmarkResult>[];
    final preparation = <String, int>{};
    final audio = <String, Object?>{
      'libraryDurationMs': track.durationMs?.toInt()
    };
    final details = <String, Object?>{
      'startedUtc': DateTime.now().toUtc().toIso8601String(),
      'foregroundOnly': true,
      'model': 'UVR-MDX-NET-Inst_HQ_4',
      'modelSha256': stemModelSha256,
      'algorithm': stemAlgorithm,
      'outputFormat': stemFormat,
      'ortArtifactVersion': Platform.isAndroid ? '1.30.0' : '1.24.3',
      'workerPriority': 'playbackFriendly',
      'audio': audio,
      'preparationUs': preparation,
      'requestedModesInOrder': modes.map((mode) => mode.name).toList(),
      'passesPerMode': passes,
    };
    Directory? work;
    PreparedStemInput? input;
    Timer? pressure;
    bool registered = false;
    var status = 'completed';

    Future<T> stage<T>(String name, Future<T> Function() action) async {
      token.check();
      final watch = Stopwatch()..start();
      try {
        final result = await action();
        return result;
      } finally {
        preparation[name] = watch.elapsedMicroseconds;
      }
    }

    void progressFor(StemBenchmarkMode? mode, int pass, StemPhase phase,
        int done, int? total) {
      if (token.cancelled) return;
      progress((
        mode: mode,
        pass: pass,
        phase: phase,
        fraction: total != null && total > 0 ? (done / total).clamp(0, 1) : null
      ));
    }

    try {
      registered = await _channel.invokeMethod<bool>('begin', id) == true;
      if (!registered) throw const StemException(StemIssue.background);
      token.check();
      session.token.nativeCancelled = () => runner.wasCancelled(id);
      await runner.releaseIdleSession();
      progressFor(null, 1, StemPhase.preparing, 0, null);
      details['device'] = await _device();
      final source = await stage('lookup', () => sources.lookup(track));
      if (source == null) {
        throw const StemException(StemIssue.sourceUnavailable);
      }
      audio.addAll(
          {'sourceBytes': source.bytes, 'sourceScheme': source.uri.scheme});
      final frames =
          (track.durationMs?.toInt() ?? 0).clamp(0, 1000000000) * 441 ~/ 10;
      final denied = await policy?.check(
          StemPriority.manual,
          32 * 1024 * 1024 +
              frames * 25 +
              (source.uri.isScheme('content') ? source.bytes : 0));
      if (denied != null) throw StemException(denied);
      if (policy != null) {
        var checking = false;
        pressure = Timer.periodic(const Duration(seconds: 6), (_) async {
          if (checking || token.cancelled) return;
          checking = true;
          try {
            final issue =
                await policy!.check(StemPriority.manual, 32 * 1024 * 1024);
            if (issue != null && !token.cancelled && pressure!.isActive) {
              await stop(issue);
            }
          } catch (_) {
            // The native pipeline also checks its working disk space.
          } finally {
            checking = false;
          }
        });
      }
      final root = await stage('workspace', () => store.createWork(id));
      work = root;
      final prepared = await stage(
          'sourceAccess',
          () => sources.prepare(
              source,
              root,
              id,
              token,
              (phase, done, total) =>
                  progressFor(null, 1, phase, done, total)));
      input = prepared;
      await stage(
          'fingerprint',
          () => runner.fingerprint(
              id,
              prepared.file,
              token,
              (phase, done, total) =>
                  progressFor(null, 1, phase, done, total)));
      final modelFile =
          await stage('modelAccess', () => model.prepare(root, id, token));

      for (final mode in modes) {
        token.check();
        if ((await sources.lookup(track))?.revision != source.revision) {
          throw const StemException(StemIssue.sourceChanged);
        }
        token.check();
        final directory =
            await Directory.fromUri(root.uri.resolve('${mode.name}/')).create();
        final samples = <Map<String, Object?>>[];
        final before = await _conditions(isPlaying);
        token.check();
        var peakRss = ProcessInfo.currentRss;
        final rss = Timer.periodic(const Duration(seconds: 1), (_) {
          peakRss = max(peakRss, ProcessInfo.currentRss);
        });
        final watch = Stopwatch()..start();
        var outcome = 'ok';
        try {
          progressFor(mode, 1, StemPhase.preparing, 0, null);
          if (mode.isQnn) {
            final ready =
                await _channel.invokeMethod<bool>('prepareQnn', mode.backend);
            if (ready != true) throw const StemBenchmarkFailure('backend');
            token.check();
          }
          await benchmarkRunner.benchmark(
              jobId: id,
              input: prepared.file,
              model: modelFile,
              work: directory,
              mode: mode,
              passes: passes,
              progress: (phase, done, total) => progressFor(mode,
                  (samples.length + 1).clamp(1, passes), phase, done, total),
              sample: (sample) => samples.add(_derive(sample)));
          if (samples.length != passes) outcome = 'incomplete';
        } catch (error) {
          outcome = error is StemBenchmarkFailure ? error.code : 'unexpected';
        } finally {
          watch.stop();
          rss.cancel();
          peakRss = max(peakRss, ProcessInfo.currentRss);
        }
        // Native workers have returned before this directory or source is released.
        await _cleanup(() => directory.delete(recursive: true));
        results.add(StemBenchmarkResult(mode, outcome, {
          'wallElapsedUs': watch.elapsedMicroseconds,
          'sampledPeakProcessRssBytes': peakRss > 0 ? peakRss : null,
          'conditionsBefore': before,
          'conditionsAfter': await _conditions(isPlaying),
          'timingSummary': _summary(samples),
          'samples': List<Map<String, Object?>>.unmodifiable(samples),
        }));
        token.check();
      }
      if ((await sources.lookup(track))?.revision != source.revision) {
        throw const StemException(StemIssue.sourceChanged);
      }
      token.check();
      if (results.any((result) => result.status != 'ok')) status = 'partial';
    } catch (error) {
      status = session.stoppedBy?.name ??
          switch (error) {
            StemException error => error.issue.name,
            FileSystemException _ => StemIssue.storage.name,
            _ => StemIssue.unexpected.name,
          };
    } finally {
      pressure?.cancel();
      token.nativeCancelled = null;
      if (registered) {
        await _cleanup(() => _channel.invokeMethod<void>('end', id));
      }
      if (input != null) await _cleanup(input.release);
      if (work != null) await _cleanup(() => store.discardWork(work!));
    }
    details['suiteElapsedUs'] = suiteTime.elapsedMicroseconds;
    details['finishedUtc'] = DateTime.now().toUtc().toIso8601String();
    return StemBenchmarkReport(status, results, details);
  }

  static Map<String, Object?> _derive(Map<String, Object?> sample) {
    final rate = sample['outputRate'] as int;
    final frames = sample['frames'] as int;
    final durationUs = frames * 1000000 / rate;
    return Map.unmodifiable({
      ...sample,
      'outputDurationMs': durationUs / 1000,
      'realTimeFactor': (sample['nativeElapsedUs'] as int) / durationUs,
    });
  }

  static Map<String, Object?> _summary(List<Map<String, Object?>> samples) {
    final reused = samples
        .where((sample) => sample['reusedSession'] == true)
        .map((sample) => sample['nativeElapsedUs'] as int)
        .toList()
      ..sort();
    final middle = reused.length ~/ 2;
    return {
      'successfulPasses': samples.length,
      'newSessionElapsedUs': samples.firstOrNull?['nativeElapsedUs'],
      'reusedSessionMedianUs': reused.isEmpty
          ? null
          : reused.length.isOdd
              ? reused[middle]
              : (reused[middle - 1] + reused[middle]) / 2,
    };
  }

  static Future<Map<String, Object?>> _device() async {
    final fields = <String, Object?>{
      'platform': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
      'processAbi': Abi.current().toString(),
      'logicalCpuCount': Platform.numberOfProcessors,
    };
    fields.addAll(await _readPlatform('device'));
    if (fields.remove('vulkanAdaptersJson') case final String adapters) {
      try {
        fields['vulkanAdapters'] = jsonDecode(adapters);
      } on FormatException {
        fields['vulkanAdapters'] = null;
      }
    }
    if (Platform.isIOS) {
      try {
        final ios = await DeviceInfoPlugin().iosInfo;
        fields.addAll({
          'model': ios.modelName,
          'modelIdentifier': ios.utsname.machine,
          'physicalDevice': ios.isPhysicalDevice
        });
      } catch (_) {}
    }
    try {
      final package = await PackageInfo.fromPlatform();
      fields.addAll(
          {'appVersion': package.version, 'appBuild': package.buildNumber});
    } catch (_) {}
    return fields;
  }

  static Future<Map<String, Object?>> _conditions(
          bool Function() isPlaying) async =>
      {
        ...await _readPlatform('conditions'),
        'playerPlaying': isPlaying(),
        'processRssBytes': ProcessInfo.currentRss,
      };

  static Future<Map<String, Object?>> _readPlatform(String method) async {
    try {
      return await _channel.invokeMapMethod<String, Object?>(method) ?? {};
    } on PlatformException {
      return {};
    } on MissingPluginException {
      return {};
    }
  }

  static Future<void> _cleanup(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {}
  }
}
