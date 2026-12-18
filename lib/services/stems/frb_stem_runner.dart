import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/src/rust/api/stem.dart' as rust;

import 'stem_benchmark.dart';
import 'stem_inference.dart';
import 'stem_models.dart';

final class FrbStemRunner implements StemRunner, StemBenchmarkRunner {
  @override
  void begin(String jobId) {
    if (!rust.reserveStemJob(jobId: jobId)) {
      throw const StemException(StemIssue.unexpected, 'Stem worker is busy');
    }
  }

  @override
  Future<void> benchmark({
    required String jobId,
    required File input,
    required File model,
    required Directory work,
    required StemBenchmarkMode mode,
    required int passes,
    required StemProgress progress,
    required void Function(Map<String, Object?>) sample,
  }) async {
    var malformedSample = false;
    await for (final event in rust.benchmarkStemAudio(
        jobId: jobId,
        inputPath: input.path,
        modelPath: model.path,
        workspace: work.path,
        backend: mode.backend,
        threads: mode.threads,
        passes: passes)) {
      switch (event.phase) {
        case rust.NativeStemPhase.benchmarkSample:
          try {
            sample(Map<String, Object?>.from(jsonDecode(event.detail!) as Map));
          } catch (_) {
            // Drain native work before releasing the input lease or workspace.
            malformedSample = true;
          }
        case rust.NativeStemPhase.finished:
          if (malformedSample) throw const StemBenchmarkFailure('incomplete');
          return;
        case rust.NativeStemPhase.error:
          if (event.fault == rust.NativeStemFault.foregroundRequired) {
            throw const StemException(StemIssue.background);
          }
          // The runtime's raw text may include an input or container path.
          throw StemBenchmarkFailure(event.fault?.name ?? 'unexpected');
        case rust.NativeStemPhase.preparing:
        case rust.NativeStemPhase.separating:
        case rust.NativeStemPhase.encoding:
          final phase = switch (event.phase) {
            rust.NativeStemPhase.preparing => StemPhase.preparing,
            rust.NativeStemPhase.separating => StemPhase.separating,
            _ => StemPhase.encoding,
          };
          progress(phase, event.done.toInt(), event.total?.toInt());
      }
    }
    throw const StemBenchmarkFailure('incomplete');
  }

  @override
  bool wasCancelled(String jobId) => rust.stemJobCancelled(jobId: jobId);

  @override
  Future<String> fingerprint(String jobId, File input,
      StemCancellation cancellation, StemProgress progress) async {
    cancellation.check();
    final result = await _collect(
        rust.fingerprintStemSource(jobId: jobId, inputPath: input.path),
        cancellation,
        progress);
    return result.sourceSha256 ??
        (throw const StemException(StemIssue.sourceUnavailable));
  }

  @override
  Future<StemOutput> run({
    required String jobId,
    required StemInferenceMode mode,
    required File model,
    required File input,
    required Directory work,
    required StemCancellation cancellation,
    required StemProgress progress,
  }) async {
    cancellation.check();
    if (mode.isQnn && !await mode.prepare()) {
      throw const StemException(StemIssue.inference, 'QNN is unavailable');
    }
    cancellation.check();
    final result = await _collect(
        rust.separateStemAudio(
            jobId: jobId,
            inputPath: input.path,
            modelPath: model.path,
            backend: mode.backend,
            threads: mode.threads,
            workspace: work.path),
        cancellation,
        progress);
    final output = result.output ??
        (throw const StemException(
            StemIssue.unexpected, 'Missing stem result'));
    return StemOutput(
        output.frames.toInt(), output.vocalsSha256, output.instrumentalSha256);
  }

  Future<rust.NativeStemEvent> _collect(Stream<rust.NativeStemEvent> stream,
      StemCancellation cancellation, StemProgress progress) async {
    await for (final event in stream) {
      if (event.phase == rust.NativeStemPhase.error) {
        final issue = switch (event.fault) {
          rust.NativeStemFault.source => StemIssue.sourceUnavailable,
          rust.NativeStemFault.model => StemIssue.model,
          rust.NativeStemFault.decode => StemIssue.decode,
          rust.NativeStemFault.inference ||
          rust.NativeStemFault.backend =>
            StemIssue.inference,
          rust.NativeStemFault.encoding => StemIssue.encoding,
          rust.NativeStemFault.storage => StemIssue.storage,
          rust.NativeStemFault.cancelled => StemIssue.cancelled,
          rust.NativeStemFault.foregroundRequired => StemIssue.background,
          _ => StemIssue.unexpected,
        };
        throw StemException(issue, event.detail);
      }
      if (event.phase == rust.NativeStemPhase.finished) {
        cancellation.check();
        return event;
      }
      // Keep listening until the native worker acknowledges cancellation.
      if (!cancellation.cancelled) {
        final phase = switch (event.phase) {
          rust.NativeStemPhase.preparing => StemPhase.preparing,
          rust.NativeStemPhase.separating => StemPhase.separating,
          _ => StemPhase.encoding,
        };
        progress(phase, event.done.toInt(), event.total?.toInt());
      }
    }
    throw const StemException(
        StemIssue.unexpected, 'Rust worker closed without a result');
  }

  @override
  Future<void> cancel(String jobId) => rust.cancelStemJob(jobId: jobId);

  @override
  Future<void> finish(String jobId) => rust.finishStemJob(jobId: jobId);

  @override
  Future<void> releaseIdleSession() => rust.releaseStemSession();
}
