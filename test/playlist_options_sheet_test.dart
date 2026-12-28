import 'dart:async';

import 'package:Bloomee/blocs/backup/backup_cubit.dart';
import 'package:Bloomee/blocs/current_playlist/cubit/current_playlist_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/library_screen.dart';
import 'package:Bloomee/screens/screen/library_views/playlist_edit_view.dart';
import 'package:Bloomee/screens/screen/library_views/playlist_screen.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

const _item = PlaylistItemProperties(
  playlistId: 42,
  playlistName: 'Late Night Radio',
  storageKey: 'Evening Mix',
  trackCount: 12,
  isPinned: true,
);

class _Library extends TestLibraryCubit {
  _Library(PlaylistItemProperties item) {
    emit(LibraryItemsLoaded(playlists: [item]));
  }

  final fetched = <String>[];
  final pinned = <int>[];
  final removed = <String>[];

  @override
  Future<List<Track>?> getPlaylistTracks(String playlistName) async {
    fetched.add(playlistName);
    return const [
      Track(
        id: 'test-track',
        title: 'Track',
        artists: [],
        thumbnail: Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false,
      ),
    ];
  }

  @override
  Future<void> togglePin(int playlistId) async => pinned.add(playlistId);

  @override
  void removePlaylistByName(String name) => removed.add(name);
}

class _Player extends TestMusicPlayer {
  final played = <Playlist>[];
  final queued = <Playlist>[];

  @override
  Future<void> playOrResumePlaylist(Playlist playlist) async =>
      played.add(playlist);

  @override
  Future<void> addPlaylistToQueue(Playlist playlist) async =>
      queued.add(playlist);
}

class _Backup extends Cubit<BackupState> implements BackupCubit {
  _Backup({required this.canShareFiles}) : super(const BackupState());

  @override
  final bool canShareFiles;

  final exports = <(String?, bool)>[];

  @override
  Future<String?> export(
      {bool share = false, String? playlistName, Rect? origin}) async {
    exports.add((playlistName, share));
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Playlist extends Cubit<CurrentPlaylistState>
    implements CurrentPlaylistCubit {
  _Playlist({
    Playlist playlist = const Playlist(title: 'Library Radio', tracks: []),
  })
      : super(CurrentPlaylistState(
          isFetched: true,
          status: CurrentPlaylistLoadStatus.success,
          totalTracks: 81,
          playlist: playlist,
        ));

  final load = Completer<Playlist>();

  @override
  String? get currentPlaylistName => null;

  @override
  Future<Playlist> ensureAllTracksLoaded() => load.future;

  @override
  Future<void> loadMoreTracks() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _surface = find.byKey(const ValueKey('playlist-options-surface'));

Finder _sheetText(String text) =>
    find.descendant(of: _surface, matching: find.text(text));

Future<(_Library, _Player, _Backup)> _mount(
  WidgetTester tester, {
  Size size = const Size(375, 812),
  ThemeMode mode = ThemeMode.light,
  Locale locale = const Locale('en'),
  double textScale = 1,
  PlaylistItemProperties item = _item,
  bool canShare = true,
  _Playlist? detail,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding =
      const FakeViewPadding(top: 24, bottom: 22, left: 8, right: 8);
  addTearDown(tester.view.reset);
  final platform = tester.binding.platformDispatcher;
  platform.platformBrightnessTestValue =
      mode == ThemeMode.dark ? Brightness.light : Brightness.dark;
  addTearDown(platform.clearPlatformBrightnessTestValue);
  final library = _Library(item);
  final player = _Player();
  final playerCubit = BloomeePlayerCubit(player);
  final backup = _Backup(canShareFiles: canShare);
  addTearDown(library.close);
  addTearDown(player.closeStreams);
  addTearDown(playerCubit.close);
  addTearDown(backup.close);
  if (detail != null) addTearDown(detail.close);

  await tester.pumpWidget(MultiBlocProvider(
    providers: [
      BlocProvider<LibraryItemsCubit>.value(value: library),
      BlocProvider<BloomeePlayerCubit>.value(value: playerCubit),
      BlocProvider<BackupCubit>.value(value: backup),
      if (detail != null)
        BlocProvider<CurrentPlaylistCubit>.value(value: detail),
    ],
    child: MaterialApp(
      theme: AppTheme().lightThemeData,
      darkTheme: AppTheme().defaultThemeData,
      themeMode: mode,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      scaffoldMessengerKey: SnackbarService.messengerKey,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: detail == null ? const LibraryScreen() : const PlaylistView(),
    ),
  ));
  await tester.pumpAndSettle();
  return (library, player, backup);
}

Future<AppLocalizations> _open(WidgetTester tester) async {
  final page =
      find.byWidgetPredicate((w) => w is LibraryScreen || w is PlaylistView);
  final labels = AppLocalizations.of(tester.element(page))!;
  await tester.tap(find.byTooltip(labels.buttonMore));
  await tester.pumpAndSettle();
  expect(_surface, findsOneWidget);
  return labels;
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + .05;
  final y = b.computeLuminance() + .05;
  return x > y ? x / y : y / x;
}

void main() {
  for (final (size, locale, scale) in [
    (const Size(375, 812), const Locale('zh'), 1.0),
    (const Size(740, 320), const Locale('de'), 2.0),
    (const Size(1280, 760), const Locale('zh'), 1.3),
  ]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
          'Three-dot menu at $size with $mode over the opposite OS theme',
          (tester) async {
        const title =
            'Spate Nacht unterwegs mit langen Titeln und weiteren Liedern';
        await _mount(tester,
            size: size,
            mode: mode,
            locale: locale,
            textScale: scale,
            item: const PlaylistItemProperties(
                playlistName: title, storageKey: title, trackCount: 12));
        final labels = await _open(tester);
        final context = tester.element(_surface);
        final theme = mode == ThemeMode.light
            ? AsterTuneTheme.liquidFrost
            : AsterTuneTheme.twilightNebula;
        final colors = theme.colors;
        final material = tester.widget<Material>(_surface);
        expect(material.color, colors.surfaceContainerLow);
        expect(material.color!.a, 1);
        final route = ModalRoute.of(context)!;
        expect(route.barrierColor, theme.modalBarrier);
        expect(route.animation!.isCompleted, isTrue);
        final rect = tester.getRect(_surface);
        expect(rect.width, lessThanOrEqualTo(520));
        expect(rect.bottom, size.height - 22);
        expect(rect.top, greaterThan(24));
        for (final (text, fill) in [
          (title, colors.surfaceContainerLow),
          (labels.playlistSongCount(12), colors.surfaceContainerLow),
          (labels.playlistPlay, colors.primaryContainer),
          (labels.playlistAddToQueue, colors.surfaceContainerLow),
          (labels.playlistDelete, colors.surfaceContainerLow),
        ]) {
          final foreground =
              tester.widget<Text>(_sheetText(text)).style!.color!;
          expect(_contrast(foreground, fill), greaterThanOrEqualTo(4.5),
              reason: text);
        }

        final close = find
            .byTooltip(MaterialLocalizations.of(context).closeButtonTooltip);
        expect(tester.getSize(close), const Size.square(48));
        final delete = _sheetText(labels.playlistDelete);
        if (size.height == 320) {
          expect(delete.hitTestable(), findsNothing);
          final scroll =
              find.descendant(of: _surface, matching: find.byType(Scrollable));
          await tester.timedDrag(
              scroll, const Offset(0, -480), const Duration(milliseconds: 500));
          await tester.pumpAndSettle();
        }
        expect(delete.hitTestable(), findsOneWidget);
        expect(close.hitTestable(), findsOneWidget);
        if (size.width > 1000) {
          await tester.tapAt(Offset(rect.left - 16, rect.center.dy));
        } else {
          await tester.tap(close);
        }
        await tester.pumpAndSettle();
        expect(_surface, findsNothing);
        if (size.height == 320) {
          await tester.longPress(find.text(title));
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.drag_handle_rounded), findsOneWidget);
          await tester.tap(find.text(labels.importDone));
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
      'Library actions keep their target and deletion requires confirmation',
      (tester) async {
    final (library, player, backup) = await _mount(tester);
    final labels = await _open(tester);

    Future<void> choose(String label) async {
      await tester.tap(_sheetText(label));
      await tester.pumpAndSettle();
      expect(_surface, findsNothing);
    }

    await choose(labels.playlistPlay);
    expect(player.played.single.title, _item.playlistName);
    await _open(tester);
    await choose(labels.playlistAddToQueue);
    expect(player.queued.single.tracks.single.id, 'test-track');
    expect(library.fetched, [_item.storageKey, _item.storageKey]);
    await _open(tester);
    await choose(labels.playlistUnpin);
    expect(library.pinned, [_item.playlistId]);
    await _open(tester);
    await choose(labels.playlistShare);
    expect(backup.exports, [(_item.storageKey, true)]);

    await _open(tester);
    await choose(labels.playlistDelete);
    expect(library.removed, isEmpty);
    await tester.tap(find.text(labels.buttonCancel));
    await tester.pumpAndSettle();
    expect(library.removed, isEmpty);
    await _open(tester);
    await choose(labels.playlistDelete);
    await tester.tap(find.text(labels.buttonDelete));
    await tester.pumpAndSettle();
    expect(library.removed, [_item.storageKey]);
  });

  testWidgets(
      'Empty playlists disable playback and the menu owns keyboard focus',
      (tester) async {
    await _mount(tester,
        canShare: false,
        item: const PlaylistItemProperties(
            playlistName: 'Empty', storageKey: 'Empty', trackCount: 0));
    final labels = await _open(tester);
    expect(_sheetText(labels.playlistEmptyState), findsOneWidget);
    expect(_sheetText(labels.playlistShare), findsNothing);
    for (final label in [labels.playlistPlay, labels.playlistAddToQueue]) {
      final action =
          find.ancestor(of: _sheetText(label), matching: find.byType(InkWell));
      expect(tester.widget<InkWell>(action).onTap, isNull);
    }
    final route = ModalRoute.of(tester.element(_surface));
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(
          ModalRoute.of(FocusManager.instance.primaryFocus!.context!), route);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
  });

  testWidgets('Editing opens after a slow load even after the sheet is gone',
      (tester) async {
    final playlist = _Playlist();
    await _mount(tester, detail: playlist);
    final labels = await _open(tester);
    expect(_sheetText(labels.playlistSongCount(81)), findsOneWidget);
    expect(_sheetText(labels.playlistPlay), findsNothing);
    await tester.tap(_sheetText(labels.playlistEdit));
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    expect(find.byType(PlaylistEditView), findsNothing);
    playlist.load.complete(playlist.state.playlist);
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistEditView), findsOneWidget);
  });

  testWidgets('Playlist info shows the full count and scrolls to its copy action',
      (tester) async {
    const title = 'Library Radio';
    const url = 'https://example.com/playlists/library-radio';
    final description =
        List.filled(20, 'Independent music for late nights.').join(' ');
    final playlist = _Playlist(
      playlist: Playlist(
        title: title,
        tracks: const [],
        description: description,
        permaURL: url,
      ),
    );
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await _mount(tester,
        size: const Size(740, 320),
        mode: ThemeMode.dark,
        textScale: 2,
        detail: playlist);
    final labels =
        AppLocalizations.of(tester.element(find.byType(PlaylistView)))!;
    final info = find.byTooltip(labels.buttonInfo);
    await Scrollable.ensureVisible(tester.element(info), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(info);
    await tester.pumpAndSettle();

    final sheet = find.byKey(const ValueKey('playlist-info-surface'));
    expect(tester.widget<Material>(sheet).color,
        AsterTuneTheme.twilightNebula.colors.surfaceContainerLow);
    expect(find.descendant(of: sheet, matching: find.text(title)),
        findsOneWidget);
    expect(
        find.descendant(
            of: sheet, matching: find.text(labels.playlistSongCount(81))),
        findsOneWidget);
    final close = find.byTooltip(
        MaterialLocalizations.of(tester.element(sheet)).closeButtonTooltip);
    final copy = find.byTooltip(labels.songInfoCopyLink);
    expect(copy.hitTestable(), findsNothing);
    await tester.ensureVisible(copy);
    await tester.pumpAndSettle();
    await tester.tap(copy);
    await tester.pump();
    expect(copied, url);
    expect(close.hitTestable(), findsOneWidget);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
  });
}
