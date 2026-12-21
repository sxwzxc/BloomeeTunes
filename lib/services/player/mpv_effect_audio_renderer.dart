import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;
// Use the exact library that MediaKit initialized, including custom runtimes.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

import 'playback_audio_filters.dart';

enum EffectAudioExportIssue {
  source,
  notDownloaded,
  unsupportedRuntime,
  render,
  cancelled
}

class EffectAudioExportException implements Exception {
  final EffectAudioExportIssue issue;
  final String? detail;

  const EffectAudioExportException(this.issue, [this.detail]);

  @override
  String toString() =>
      'Audio export: ${issue.name}${detail == null ? '' : ' ($detail)'}';
}

class EffectAudioExportCancellation {
  bool _cancelled = false;
  SendPort? _worker;

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _worker?.send(null);
  }

  void check() {
    if (_cancelled) {
      throw const EffectAudioExportException(EffectAudioExportIssue.cancelled);
    }
  }

  void _attach(SendPort worker) {
    _worker = worker;
    if (_cancelled) worker.send(null);
  }
}

typedef EffectAudioRender = Future<void> Function(
    Uri source,
    File output,
    AudioEffectsRenderProfile profile,
    EffectAudioExportCancellation cancellation,
    void Function(double?) progress);

class MpvEffectAudioRenderer {
  final String? libraryPath;
  const MpvEffectAudioRenderer({this.libraryPath});

  Future<void> call(
      Uri source,
      File output,
      AudioEffectsRenderProfile profile,
      EffectAudioExportCancellation cancellation,
      void Function(double?) progress) async {
    cancellation.check();
    final events = ReceivePort();
    try {
      await Isolate.spawn(
        _renderInIsolate,
        (
          library: libraryPath ?? NativeLibrary.path,
          source: source,
          path: output.path,
          profile: profile,
          events: events.sendPort
        ),
        onExit: events.sendPort,
        onError: events.sendPort,
        debugName: 'effect-audio-export',
      );
      await for (final event in events) {
        switch (event) {
          case SendPort worker:
            cancellation._attach(worker);
          case double progressValue:
            if (!cancellation.isCancelled) progress(progressValue);
          case EffectAudioExportException failure:
            cancellation.check();
            throw failure;
          case true:
            cancellation.check();
            return;
          case _:
            cancellation.check();
            throw EffectAudioExportException(
                EffectAudioExportIssue.render,
                event is List
                    ? event.firstOrNull?.toString()
                    : 'Renderer exited early');
        }
      }
    } finally {
      cancellation._worker = null;
      events.close();
    }
  }
}

typedef _RenderRequest = ({
  String library,
  Uri source,
  String path,
  AudioEffectsRenderProfile profile,
  SendPort events
});

Future<void> _renderInIsolate(_RenderRequest request) async {
  final commands = ReceivePort();
  var cancelled = false;
  commands.listen((_) => cancelled = true);
  request.events.send(commands.sendPort);
  Object result;
  try {
    await _writeWithMpv(request, isCancelled: () => cancelled);
    _verifyWave(File(request.path));
    result = true;
  } on EffectAudioExportException catch (error) {
    result = error;
  } catch (error) {
    result =
        EffectAudioExportException(EffectAudioExportIssue.render, '$error');
  } finally {
    commands.close();
  }
  Isolate.exit(request.events, result);
}

Future<void> _writeWithMpv(_RenderRequest request,
    {required bool Function() isCancelled}) async {
  final api = mpv.MPV(ffi.DynamicLibrary.open(request.library));
  final handle = api.mpv_create();
  if (handle == ffi.nullptr) {
    throw const EffectAudioExportException(
        EffectAudioExportIssue.unsupportedRuntime);
  }
  final arena = Arena();
  ffi.Pointer<ffi.Int8> text(String value) =>
      value.toNativeUtf8(allocator: arena).cast();
  void Function()? releaseSource;
  void check(int code, String operation,
      [EffectAudioExportIssue issue = EffectAudioExportIssue.render]) {
    if (code >= 0) return;
    final detail = api.mpv_error_string(code).cast<Utf8>().toDartString();
    throw EffectAudioExportException(issue, '$operation: $detail');
  }

  try {
    final options = {
      'config': 'no',
      'terminal': 'no',
      'idle': 'yes',
      'untimed': 'yes',
      'ao': 'pcm',
      'ao-pcm-file': request.path,
      'ao-pcm-waveheader': 'yes',
      'audio-format': 's16',
      'audio-pitch-correction': 'yes',
      'vid': 'no',
      'sid': 'no',
      'autoload-files': 'no',
      'load-scripts': 'no',
      'access-references': 'no',
      'speed': '${request.profile.speed}',
      'af': request.profile.filterGraph,
    };
    for (final entry in options.entries) {
      check(
          api.mpv_set_option_string(handle, text(entry.key), text(entry.value)),
          entry.key,
          EffectAudioExportIssue.unsupportedRuntime);
    }
    // Mobile builds without Lua do not register this option.
    final ytdl = api.mpv_set_option_string(handle, text('ytdl'), text('no'));
    if (ytdl != mpv.mpv_error.MPV_ERROR_OPTION_NOT_FOUND) check(ytdl, 'ytdl');
    check(api.mpv_initialize(handle), 'initialize');
    check(api.mpv_request_log_messages(handle, text('error')), 'log');

    String source;
    if (request.source.isScheme('file')) {
      source = request.source.toFilePath();
    } else if (Platform.isAndroid && request.source.isScheme('content')) {
      // Open an independent descriptor; the playback deck may close its own
      // descriptor as soon as the user changes songs.
      final helper = ffi.DynamicLibrary.open('libmediakitandroidhelper.so');
      final open = helper.lookupFunction<
              ffi.Int32 Function(ffi.Pointer<ffi.Int8>),
              int Function(ffi.Pointer<ffi.Int8>)>(
          'MediaKitAndroidHelperOpenFileDescriptor');
      final close = helper.lookupFunction<ffi.Void Function(ffi.Int32),
          void Function(int)>('MediaKitAndroidHelperCloseFileDescriptor');
      final fd = open(text(request.source.toString()));
      if (fd <= 0) {
        throw const EffectAudioExportException(EffectAudioExportIssue.source);
      }
      releaseSource = () => close(fd);
      source = 'fd://$fd';
    } else {
      throw const EffectAudioExportException(EffectAudioExportIssue.source);
    }

    final args = arena<ffi.Pointer<ffi.Int8>>(3);
    args[0] = text('loadfile');
    args[1] = text(source);
    check(api.mpv_command(handle, args), 'loadfile');
    final position = text('time-pos');
    final duration = text('duration');
    final dspRate = request.profile.filterGraph.contains('bloomee-dsp=')
        ? text('audio-params/samplerate')
        : null;
    double? getNumber(ffi.Pointer<ffi.Int8> name) {
      final value = api.mpv_get_property_string(handle, name);
      if (value == ffi.nullptr) return null;
      try {
        return double.tryParse(value.cast<Utf8>().toDartString());
      } finally {
        api.mpv_free(value.cast());
      }
    }

    final clock = Stopwatch()..start();
    final watchdog = Stopwatch()..start();
    double? lastPosition;
    while (!isCancelled()) {
      final event = api.mpv_wait_event(handle, 0.05).ref;
      switch (event.event_id) {
        case mpv.mpv_event_id.MPV_EVENT_AUDIO_RECONFIG:
          final rate = dspRate == null ? null : getNumber(dspRate);
          // The playback adapter bypasses this filter outside its supported
          // rates. An export must not label bypassed output as processed.
          if (rate != null && (rate < 8000 || rate > 192000)) {
            throw EffectAudioExportException(EffectAudioExportIssue.render,
                'Bloomee DSP does not support $rate Hz');
          }
        case mpv.mpv_event_id.MPV_EVENT_LOG_MESSAGE:
          final message = event.data.cast<mpv.mpv_event_log_message>().ref;
          throw EffectAudioExportException(EffectAudioExportIssue.render,
              message.text.cast<Utf8>().toDartString().trim());
        case mpv.mpv_event_id.MPV_EVENT_END_FILE:
          final end = event.data.cast<mpv.mpv_event_end_file>().ref;
          check(end.error, 'decode');
          if (end.reason == mpv.mpv_end_file_reason.MPV_END_FILE_REASON_EOF) {
            return;
          }
          throw const EffectAudioExportException(
              EffectAudioExportIssue.render, 'No audio EOF');
        case mpv.mpv_event_id.MPV_EVENT_SHUTDOWN:
        case mpv.mpv_event_id.MPV_EVENT_QUEUE_OVERFLOW:
          throw const EffectAudioExportException(
              EffectAudioExportIssue.render, 'mpv stopped');
      }
      if (clock.elapsedMilliseconds >= 200) {
        clock.reset();
        final pos = getNumber(position);
        if (pos != lastPosition) watchdog.reset();
        lastPosition = pos;
        final total = getNumber(duration);
        if (pos != null &&
            pos.isFinite &&
            total != null &&
            total.isFinite &&
            total > 0) {
          request.events.send((pos / total).clamp(0.0, 0.99).toDouble());
        }
        if (watchdog.elapsed > const Duration(seconds: 45)) {
          throw const EffectAudioExportException(
              EffectAudioExportIssue.render, 'No audio progress');
        }
      }
      // Yield so cancellation can interrupt the next event wait.
      await Future<void>.delayed(Duration.zero);
    }
    throw const EffectAudioExportException(EffectAudioExportIssue.cancelled);
  } finally {
    api.mpv_terminate_destroy(handle);
    releaseSource?.call();
    arena.releaseAll();
  }
}

// EOF alone does not prove a usable export: the PCM driver does not report
// every short write. Check the header after mpv closes the file.
void _verifyWave(File wave) {
  const invalid = EffectAudioExportException(
      EffectAudioExportIssue.render, 'Missing or incomplete WAV data');
  final file = wave.openSync();
  try {
    final length = file.lengthSync();
    if (length < 44) throw invalid;
    final header = file.readSync(12);
    int uint32(Uint8List bytes, int offset) =>
        ByteData.sublistView(bytes).getUint32(offset, Endian.little);
    String tag(Uint8List bytes, int offset) =>
        String.fromCharCodes(bytes, offset, offset + 4);
    if (tag(header, 0) != 'RIFF' ||
        tag(header, 8) != 'WAVE' ||
        uint32(header, 4) + 8 != length) {
      throw invalid;
    }
    int? frameBytes;
    int offset = 12;
    while (offset + 8 <= length && offset < 65536) {
      file.setPositionSync(offset);
      final chunk = file.readSync(8);
      final size = uint32(chunk, 4);
      if (offset + 8 + size > length) throw invalid;
      switch (tag(chunk, 0)) {
        case 'fmt ' when size >= 16:
          final fmt = ByteData.sublistView(file.readSync(16));
          final channels = fmt.getUint16(2, Endian.little);
          if (fmt.getUint16(14, Endian.little) != 16 ||
              channels == 0 ||
              fmt.getUint32(4, Endian.little) == 0) {
            throw invalid;
          }
          frameBytes = fmt.getUint16(12, Endian.little);
          if (frameBytes != channels * 2) throw invalid;
        case 'data':
          if (frameBytes == null ||
              size < frameBytes ||
              size % frameBytes != 0) {
            throw invalid;
          }
          return;
      }
      offset += 8 + size + (size & 1);
    }
    throw invalid;
  } finally {
    file.closeSync();
  }
}
