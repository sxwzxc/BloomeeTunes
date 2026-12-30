import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps visual playback active across a transient native pause', () {
    expect(
      resolveVisualPlaying(
        nativePlaying: false,
        previousVisualPlaying: true,
        playIntent: true,
        hasMedia: true,
        state: EngineState.buffering,
      ),
      isTrue,
    );
  });

  test('keeps visual playback active while an automatic deck handoff loads',
      () {
    expect(
      resolveVisualPlaying(
        nativePlaying: false,
        previousVisualPlaying: true,
        playIntent: true,
        hasMedia: true,
        state: EngineState.loading,
      ),
      isTrue,
    );
  });

  test('does not mask an explicit pause', () {
    expect(
      resolveVisualPlaying(
        nativePlaying: false,
        previousVisualPlaying: true,
        playIntent: false,
        hasMedia: true,
        state: EngineState.ready,
      ),
      isFalse,
    );
  });

  test('does not resurrect a completed or failed track', () {
    for (final state in [EngineState.completed, EngineState.error]) {
      expect(
        resolveVisualPlaying(
          nativePlaying: false,
          previousVisualPlaying: true,
          playIntent: true,
          hasMedia: true,
          state: state,
        ),
        isFalse,
      );
    }
  });
}
