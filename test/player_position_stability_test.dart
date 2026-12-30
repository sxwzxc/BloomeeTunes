import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('drops duplicate native clock samples', () {
    expect(
      acceptNativePositionSample(
        previous: const Duration(seconds: 12),
        next: const Duration(seconds: 12),
        playing: true,
        seeking: false,
        switchingTrack: false,
      ),
      isFalse,
    );
  });

  test('drops short backwards corrections while playing', () {
    expect(
      acceptNativePositionSample(
        previous: const Duration(seconds: 12),
        next: const Duration(milliseconds: 11500),
        playing: true,
        seeking: false,
        switchingTrack: false,
      ),
      isFalse,
    );
    expect(
      acceptNativePositionSample(
        previous: const Duration(seconds: 12),
        next: const Duration(milliseconds: 11400),
        playing: true,
        seeking: false,
        switchingTrack: false,
      ),
      isFalse,
    );
  });

  test('keeps forward samples and large recovery jumps', () {
    expect(
      acceptNativePositionSample(
        previous: const Duration(seconds: 12),
        next: const Duration(milliseconds: 12100),
        playing: true,
        seeking: false,
        switchingTrack: false,
      ),
      isTrue,
    );
    expect(
      acceptNativePositionSample(
        previous: const Duration(seconds: 12),
        next: const Duration(seconds: 10),
        playing: true,
        seeking: false,
        switchingTrack: false,
      ),
      isTrue,
    );
  });

  test('keeps backwards samples for explicit seeks, pauses, and deck switches',
      () {
    bool accept({
      bool playing = true,
      bool seeking = false,
      bool switchingTrack = false,
    }) =>
        acceptNativePositionSample(
          previous: const Duration(seconds: 12),
          next: const Duration(seconds: 11),
          playing: playing,
          seeking: seeking,
          switchingTrack: switchingTrack,
        );

    for (final accepted in [
      accept(seeking: true),
      accept(switchingTrack: true),
      accept(playing: false),
    ]) {
      expect(
        accepted,
        isTrue,
      );
    }
  });
}
