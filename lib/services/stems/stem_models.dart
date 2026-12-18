import 'dart:io';

import 'package:Bloomee/core/models/exported.dart' show Track;

import 'stem_inference.dart';

enum StemMode { original, vocals, instrumental }

enum StemPriority { lookahead, manual }

class StemNotice {
  final String title;
  final String cancel;
  const StemNotice({required this.title, required this.cancel});
}

enum StemPhase {
  queued,
  preparing,
  separating,
  encoding,
  committing,
  cancelling,
  cancelled,
  succeeded,
  interrupted,
  failed;

  bool get terminal => switch (this) {
        cancelled || succeeded || interrupted || failed => true,
        _ => false,
      };
}

enum StemIssue {
  unsupportedSource,
  sourceUnavailable,
  sourceNotDownloaded,
  sourceChanged,
  model,
  decode,
  inference,
  encoding,
  storage,
  lowBattery,
  thermal,
  memory,
  background,
  corrupt,
  cancelled,
  unexpected,
}

class StemException implements Exception {
  final StemIssue issue;
  final Object? cause;

  const StemException(this.issue, [this.cause]);

  @override
  String toString() => cause == null ? issue.name : '${issue.name}: $cause';
}

/// A readable registered local input, not necessarily the active playback URI.
class StemSource {
  final String trackId;
  final Uri uri;
  final String revision;
  final int bytes;

  const StemSource(this.trackId, this.uri, this.revision, this.bytes);
}

/// Keeps the original read access alive until the job no longer needs the file.
final class PreparedStemInput {
  final File file;
  final Future<void> Function()? _release;

  const PreparedStemInput(this.file, {Future<void> Function()? release})
      : _release = release;

  Future<void> release() async => _release?.call();
}

class StemJob {
  final String id;
  final String trackId;
  final StemPriority priority;
  final StemPhase phase;
  final double progress;
  final bool determinate;
  final Duration? remaining;
  final StemIssue? issue;

  const StemJob({
    required this.id,
    required this.trackId,
    required this.priority,
    this.phase = StemPhase.queued,
    this.progress = 0,
    this.determinate = true,
    this.remaining,
    this.issue,
  });
}

typedef StemQueueItem = ({Track track, StemJob job});

class StemQueueState {
  final String? currentTrackId;
  final StemQueueItem? active;
  final List<StemQueueItem> waiting;
  final List<StemQueueItem> retryable;

  const StemQueueState({
    this.currentTrackId,
    this.active,
    this.waiting = const [],
    this.retryable = const [],
  });
}

class StemOutput {
  final int frames;
  final String vocalsSha256;
  final String instrumentalSha256;

  const StemOutput(this.frames, this.vocalsSha256, this.instrumentalSha256);
}

class StemBundle {
  final String trackId;
  final String id;
  final String sourceRevision;
  final String sourceSha256;
  final Directory directory;
  final StemOutput output;
  final String? trackTitle;

  const StemBundle({
    required this.trackId,
    required this.id,
    required this.sourceRevision,
    required this.sourceSha256,
    required this.directory,
    required this.output,
    this.trackTitle,
  });

  File file(StemMode mode) {
    if (mode == StemMode.original) throw ArgumentError.value(mode);
    return File.fromUri(directory.uri.resolve('${mode.name}.flac'));
  }
}

class StemCacheStats {
  final int tracks;
  final int bytes;
  const StemCacheStats(this.tracks, this.bytes);
}

typedef StemAvailability = ({
  bool eligible,
  StemBundle? bundle,
  StemIssue? issue
});

/// Immutable identity of a prepared playback asset (not a song identity).
typedef PlaybackPlanKey = ({
  String trackId,
  StemMode mode,
  String? sourceRevision,
  Uri uri,
  String? bundleId,
});

class PlaybackPlan {
  final PlaybackPlanKey key;
  final Uri? analysisUri;
  final StemBundle? bundle;

  const PlaybackPlan(this.key, {this.analysisUri, this.bundle});

  Uri get uri => key.uri;
  StemMode get mode => key.mode;
}

typedef StemProgress = void Function(StemPhase phase, int done, int? total);

class StemCancellation {
  bool _cancelled = false;
  bool Function()? nativeCancelled;
  bool get cancelled => _cancelled;
  void cancel() => _cancelled = true;

  void check() {
    if (_cancelled || nativeCancelled?.call() == true) {
      throw const StemException(StemIssue.cancelled);
    }
  }
}

abstract interface class StemSourceAccess {
  bool supports(Track track);
  Future<StemSource?> lookup(Track track);
  Future<PreparedStemInput> prepare(StemSource source, Directory work,
      String jobId, StemCancellation cancellation, StemProgress progress);
  Future<void> cancel(String jobId);
}

abstract interface class StemRunner {
  void begin(String jobId);
  bool wasCancelled(String jobId);
  Future<String> fingerprint(String jobId, File input,
      StemCancellation cancellation, StemProgress progress);
  Future<StemOutput> run({
    required String jobId,
    required StemInferenceMode mode,
    required File model,
    required File input,
    required Directory work,
    required StemCancellation cancellation,
    required StemProgress progress,
  });

  Future<void> cancel(String jobId);
  Future<void> finish(String jobId);
  Future<void> releaseIdleSession();
}

abstract interface class StemScheduler {
  StemJob? jobFor(String trackId);
  Future<void> request(Track track, StemPriority priority,
      {StemNotice? notice});
  Future<void> cancel(String trackId);
}
