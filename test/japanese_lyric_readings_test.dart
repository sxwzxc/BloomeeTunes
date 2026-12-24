import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/screens/screen/player_views/plain_lyric_body.dart';
import 'package:Bloomee/services/lyrics/japanese_lyric_readings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

void main() {
  test(
      'ordinary Chinese and kana-only lyrics do not need a Japanese dictionary',
      () {
    expect(isJapaneseLyrics(['\u6211\u5728\u8fd9\u91cc', '\u9752\u5929']),
        isFalse);
    expect(isJapaneseLyrics(['\u3053\u3068\u3070\u3060\u3051']), isFalse);
    expect(
        isJapaneseLyrics([
          '\u98a8\u304c\u5439\u304f',
          '\u5929\u7a7a',
        ]),
        isTrue);
    expect(
        needsJapaneseReading('\u98a8\u304c', covered: const [
          ParsedLyricRuby(textStart: 0, textEnd: 1, reading: '\u304b\u305c'),
        ]),
        isFalse);
    expect(
        needsJapaneseReading('\u98a8\u304c\u5439\u304f', covered: const [
          ParsedLyricRuby(textStart: 0, textEnd: 1, reading: '\u304b\u305c'),
        ]),
        isTrue);
  });

  test('offline dictionary picks contextual readings at original glyph offsets',
      () async {
    const line = '\u6d77\u3078\u884c\u304f\u3002\u4ed5\u4e8b\u3092\u884c\u3046';
    const inflection = '\u672c\u3092\u8aad\u3080';
    final job = JapaneseLyricReadingJob([line, inflection]);
    addTearDown(job.cancel);
    final readings = await job.result;
    final a = line.indexOf('\u884c');
    final b = line.lastIndexOf('\u884c');
    expect(
        readings[line]?.map((r) => (r.textStart, r.textEnd, r.reading)),
        containsAllInOrder([
          (a, a + 1, '\u3044'),
          (b, b + 1, '\u304a\u3053\u306a'),
        ]));
    expect(
        readings[inflection]?.any((r) =>
            inflection.substring(r.textStart, r.textEnd) == '\u8aad' &&
            r.reading == '\u3088'),
        isTrue);
  });

  test('cancelling a batch before startup does not deliver readings', () async {
    final job = JapaneseLyricReadingJob(['\u98a8\u304c\u5439\u304f']);
    job.cancel();
    expect(await job.result, isEmpty);
  });

  testWidgets('display fills missing readings without replacing authored ones',
      (tester) async {
    const text = '\u98a8\u304c\u5439\u304f';
    const line = ParsedLyric(
      text: text,
      start: Duration.zero,
      ruby: [
        ParsedLyricRuby(textStart: 0, textEnd: 1, reading: '\u304b\u305c')
      ],
      supplements: [
        LyricSupplement(LyricSupplementKind.translation, 'The wind blows')
      ],
    );
    final settings = TestSettingsCubit(
        theme: PlayerTheme.defaults.copyWith(
      lyricsShowPronunciation: false,
    ));
    addTearDown(settings.close);
    await tester.pumpWidget(BlocProvider<SettingsCubit>.value(
      value: settings,
      child: const MaterialApp(
          home: Center(
              child: PlainLyricBody(
        text: text,
        lines: [line],
        style: TextStyle(fontSize: 25),
        companionColor: Colors.black,
      ))),
    ));
    final authored = find.text('\u304b\u305c');
    final generated = find.text('\u3075');
    final translation = find.text('The wind blows');
    expect(authored, findsNothing);
    expect(generated, findsNothing);
    expect(translation, findsOneWidget);

    Future<void> show(bool enabled) async {
      await settings.setPlayerTheme(settings.state.playerTheme.copyWith(
        lyricsShowPronunciation: enabled,
      ));
      await tester.pumpAndSettle();
    }

    await show(true);
    for (var i = 0; i < 120 && generated.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(authored, findsOneWidget);
    expect(generated, findsOneWidget);
    expect(line.ruby, hasLength(1),
        reason: 'generated readings are display-only');
    await show(false);
    expect(authored, findsNothing);
    expect(generated, findsNothing);
    expect(translation, findsOneWidget);
    await show(true);
    expect(generated, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
