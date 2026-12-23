import 'dart:io';
import 'dart:math';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/queue_manager.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';

import 'support/isar_test_support.dart';

Track _t(String id) => Track(
    id: id,
    title: id,
    artists: const [],
    thumbnail: const Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);

List<Track> _tracks(String ids) => [for (final id in ids.split('')) _t(id)];

QueueManager _queue(String ids, {int index = 0}) =>
    QueueManager(random: Random(7))..loadTracks(_tracks(ids), index: index);

String _ids(QueueManager q) => q.tracks.map((t) => t.id).join();

void main() {
  group('restored session', () {
    late Directory directory;
    late Isar isar;

    Future<void> openDatabase() async {
      isar = await Isar.open(DBProvider.schemas,
          directory: directory.path, name: 'queue_session', inspector: false);
      DBProvider.db = Future.value(isar);
    }

    setUpAll(initializeTestIsar);
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('bloomee_queue_test_');
      await openDatabase();
    });
    tearDown(() async {
      if (isar.isOpen) await isar.close();
      await directory.delete(recursive: true);
    });

    test('keeps shuffle order, original order, current track and loop all',
        () async {
      final before = _queue('abcde', index: 2)..setShuffle(true);
      before.addPlayNext(_t('x'));
      before.jumpTo(2);
      final shuffled = _ids(before);
      final current = before.currentTrack!.id;
      await before.persistQueueState(loopMode: LoopMode.all);
      before.dispose();
      await isar.close();
      await openDatabase();

      final restored = QueueManager(random: Random(129));
      addTearDown(restored.dispose);
      expect(await restored.restoreQueueState(), LoopMode.all);
      expect(restored.shuffleMode.value, isTrue);
      expect(_ids(restored), shuffled);
      expect(restored.currentTrack!.id, current);
      restored.jumpTo(1);
      expect(restored.currentTrack!.id, 'x');
      expect(restored.currentWasShuffled, isFalse);
      restored.jumpTo(2);
      expect(restored.currentWasShuffled, isTrue);

      restored.setShuffle(false);
      expect(_ids(restored), 'abcxde');
      expect(restored.currentTrack!.id, current);
      await restored.persistQueueState(loopMode: LoopMode.off);
      final reopened = QueueManager();
      addTearDown(reopened.dispose);
      expect(await reopened.restoreQueueState(), LoopMode.off);
      expect(reopened.shuffleMode.value, isFalse);
      expect(_ids(reopened), 'abcxde');
    });

    test('remembers playback modes even with no tracks', () async {
      final before = QueueManager()..setShuffle(true);
      addTearDown(before.dispose);
      await before.persistQueueState(loopMode: LoopMode.one);

      final restored = QueueManager();
      addTearDown(restored.dispose);
      expect(await restored.restoreQueueState(), LoopMode.one);
      expect(restored.isEmpty, isTrue);
      expect(restored.shuffleMode.value, isTrue);
    });

    test('restores the original queue cursor after temporary playback', () async {
      final before = _queue('abcd', index: 1);
      addTearDown(before.dispose);
      before.selectTemporaryTrack(_t('x'));
      await before.persistQueueState(loopMode: LoopMode.off);

      final restored = QueueManager();
      addTearDown(restored.dispose);
      expect(await restored.restoreQueueState(), LoopMode.off);
      expect(_ids(restored), 'abcd');
      expect(restored.currentTrack?.id, 'b');
      expect(restored.peekNext()?.id, 'c');
    });

    test('restores an older queue with sequential playback defaults', () async {
      await TrackDAO(DBProvider.db).upsertTracks(_tracks('abc'));
      await SettingsDAO(DBProvider.db).putSettingStr(
        SettingKeys.lastQueueState,
        '{"v":2,"trackIds":["a","missing","b","c"],"currentIndex":2,'
        '"queueTitle":"Mix"}',
      );
      final restored = QueueManager();
      addTearDown(restored.dispose);
      expect(await restored.restoreQueueState(), LoopMode.off);
      expect(restored.shuffleMode.value, isFalse);
      expect(_ids(restored), 'abc');
      expect(restored.currentTrack?.id, 'b');
      expect(restored.queueTitle.value, 'Mix');
    });
  });

  group('navigation', () {
    test('next/previous stop at the ends unless looping all', () {
      final q = _queue('abc', index: 2);
      expect(q.peekNext(), isNull);
      expect(q.advanceToNext(), isFalse);
      expect(q.peekNext(loopMode: LoopMode.all)?.id, 'a');
      expect(q.advanceToNext(loopMode: LoopMode.all), isTrue);
      expect(q.currentTrack?.id, 'a');
      expect(q.advanceToPrevious(), isFalse);
      expect(q.advanceToPrevious(loopMode: LoopMode.all), isTrue);
      expect(q.currentTrack?.id, 'c');
    });

    test('load drops duplicates and keeps the chosen track current', () {
      final q = QueueManager()
        ..loadTracks(_tracks('abac'), index: 3, title: 'Mix');
      expect(_ids(q), 'abc');
      expect(q.currentTrack?.id, 'c');
      expect(q.queueTitle.value, 'Mix');
    });

    test('remaining counts tracks after the current one', () {
      expect(_queue('abcd', index: 1).remaining, 2);
      expect(QueueManager().remaining, 0);
    });
  });

  group('temporary playback', () {
    test('successive selections do not change which track comes next', () {
      final q = QueueManager()
        ..loadTracks(_tracks('abcd'), index: 1, title: 'Mix');
      addTearDown(q.dispose);
      q.selectTemporaryTrack(_t('x'));
      q.selectTemporaryTrack(_t('y'));

      expect(q.currentTrack?.id, 'y');
      expect(q.queueTitle.value, 'Mix');
      expect(_ids(q), 'abcd');
      expect(q.peekNext()?.id, 'c');
      expect(q.advanceToNext(), isTrue);
      expect(q.currentTrack?.id, 'c');
      expect(q.isPlayingTemporaryTrack, isFalse);
    });

    test('an upcoming search hit keeps its original place in shuffle order', () {
      final q = _queue('abcdef', index: 2)..setShuffle(true);
      addTearDown(q.dispose);
      final original = q.tracks;
      final expected = original.skip(1).map((track) => track.id).toList();
      q.selectTemporaryTrack(original.last);

      expect(q.currentTrack?.id, expected.last);
      expect(q.tracks, orderedEquals(original));
      expect(q.shuffleMode.value, isTrue);
      final played = <String>[];
      while (q.advanceToNext()) {
        played.add(q.currentTrack!.id);
      }
      expect(played, expected);
      q.setShuffle(false);
      expect(_ids(q), 'abcdef');
    });

    test('previous returns to the interrupted track and jump clears the one-off',
        () {
      final q = _queue('abcd', index: 1);
      addTearDown(q.dispose);
      q.selectTemporaryTrack(_t('x'));
      expect(q.advanceToPrevious(), isTrue);
      expect(q.currentTrack?.id, 'b');

      q.selectTemporaryTrack(_t('y'));
      q.jumpTo(3);
      expect(q.currentTrack?.id, 'd');
      expect(q.peekNext(), isNull);
    });

    test('an empty queue starts with only the selected track', () {
      final q = QueueManager();
      addTearDown(q.dispose);
      q.selectTemporaryTrack(_t('x'));
      expect(_ids(q), 'x');
      expect(q.currentTrack?.id, 'x');
      expect(q.peekNext(), isNull);
    });
  });

  group('add to queue', () {
    test('appends a new track', () {
      final q = _queue('abc', index: 1);
      expect(q.addTrack(_t('d')), isTrue);
      expect(_ids(q), 'abcd');
      expect(q.currentTrack?.id, 'b');
    });

    test('leaves current and upcoming tracks where they are', () {
      final q = _queue('abc', index: 1);
      expect(q.addTrack(_t('b')), isFalse);
      expect(q.addTrack(_t('c')), isFalse);
      expect(_ids(q), 'abc');
    });

    test('moves an already played track to the end so it plays again', () {
      final q = _queue('abcd', index: 2);
      expect(q.addTrack(_t('a')), isTrue);
      expect(_ids(q), 'bcda');
      expect(q.currentTrack?.id, 'c');
    });

    test('batch add skips anything already queued', () {
      final q = _queue('abc', index: 2);
      expect(q.addTracks(_tracks('adbe')), 2);
      expect(_ids(q), 'abcde');
      expect(q.currentTrack?.id, 'c');
    });
  });

  group('play next', () {
    test('inserts after the current track, latest first', () {
      final q = _queue('abc');
      q.addPlayNext(_t('x'));
      q.addPlayNext(_t('y'));
      expect(_ids(q), 'ayxbc');
      expect(q.peekNext()?.id, 'y');
    });

    test('moves an already queued track right after the current one', () {
      final upcoming = _queue('abcde', index: 1)..addPlayNext(_t('e'));
      expect(_ids(upcoming), 'abecd');
      expect(upcoming.currentTrack?.id, 'b');

      final played = _queue('abcde', index: 3)..addPlayNext(_t('a'));
      expect(_ids(played), 'bcdae');
      expect(played.currentTrack?.id, 'd');
    });

    test('is a no-op for the current track', () {
      final q = _queue('abc', index: 1);
      expect(q.addPlayNext(_t('b')), isFalse);
      expect(_ids(q), 'abc');
    });

    test('on an empty queue the track becomes current', () {
      final q = QueueManager()..addPlayNext(_t('a'));
      expect(q.currentTrack?.id, 'a');
    });
  });

  group('edit', () {
    test('cannot remove the current track', () {
      final q = _queue('abc', index: 1);
      expect(q.removeTrackAt(1), isFalse);
      expect(q.removeTrackAt(5), isFalse);
      expect(q.removeTrackAt(-1), isFalse);
      expect(_ids(q), 'abc');
    });

    test('removing before the current track keeps it current', () {
      final q = _queue('abcd', index: 2);
      expect(q.removeTrackAt(0), isTrue);
      expect(_ids(q), 'bcd');
      expect(q.currentTrack?.id, 'c');
      expect(q.removeTrackAt(2), isTrue);
      expect(q.currentTrack?.id, 'c');
    });

    test('reorder uses Flutter indexes and follows the current track', () {
      final q = _queue('abcd', index: 1);
      q.moveTrack(0, 3); // a after c
      expect(_ids(q), 'bcad');
      expect(q.currentTrack?.id, 'b');
      q.moveTrack(0, 4); // current b to the end
      expect(_ids(q), 'cadb');
      expect(q.currentTrack?.id, 'b');
      q.moveTrack(2, 0); // d to the top
      expect(_ids(q), 'dcab');
      expect(q.currentTrack?.id, 'b');
    });

    test('clear keeps only the current track', () {
      final q = _queue('abc', index: 1)..clearQueue();
      expect(_ids(q), 'b');
      expect(q.currentTrack?.id, 'b');
    });

    test('insert keeps the current track current', () {
      final q = _queue('abc', index: 1)..insertTrack(0, _t('x'));
      expect(_ids(q), 'xabc');
      expect(q.currentTrack?.id, 'b');
    });
  });

  group('replace', () {
    test('swaps in place', () {
      final q = _queue('abc', index: 1);
      expect(q.replaceTrack('b', _t('x')), isTrue);
      expect(_ids(q), 'axc');
      expect(q.currentTrack?.id, 'x');
      expect(q.replaceTrack('zz', _t('y')), isFalse);
    });

    test('drops the other copy when the replacement is already queued', () {
      final later = _queue('abcd', index: 1)..replaceTrack('b', _t('d'));
      expect(_ids(later), 'adc');
      expect(later.currentTrack?.id, 'd');

      final earlier = _queue('abcd', index: 3)..replaceTrack('c', _t('a'));
      expect(_ids(earlier), 'bad');
      expect(earlier.currentTrack?.id, 'd');

      final current = _queue('abcd', index: 0)..replaceTrack('c', _t('a'));
      expect(_ids(current), 'bad');
      expect(current.currentTrack?.id, 'a');
    });
  });

  group('shuffle', () {
    test('the shown queue is the play order, current first', () {
      final q = _queue('abcdefgh', index: 3)..setShuffle(true);
      expect(q.currentIndex, 0);
      expect(q.currentTrack?.id, 'd');
      expect(q.tracks.map((t) => t.id).toSet(), 'abcdefgh'.split('').toSet());

      final order = <String>[q.currentTrack!.id];
      while (q.advanceToNext()) {
        order.add(q.currentTrack!.id);
      }
      expect(order.join(), _ids(q), reason: 'every track plays, in order');
    });

    test('turning it off restores the order and keeps the current track', () {
      final q = _queue('abcdef', index: 2)..setShuffle(true);
      q.advanceToNext();
      final current = q.currentTrack!.id;
      q.setShuffle(false);
      expect(_ids(q), 'abcdef');
      expect(q.currentTrack?.id, current);
    });

    test('edits made while shuffled carry over when unshuffling', () {
      final q = _queue('abcdef', index: 2)..setShuffle(true);
      q.addTrack(_t('x'));
      q.addPlayNext(_t('y'));
      q.removeTrackAt(q.tracks.indexWhere((t) => t.id == 'e'));
      q.replaceTrack('a', _t('z'));
      q.setShuffle(false);
      expect(_ids(q), 'zbcydfx');
      expect(q.currentTrack?.id, 'c');
    });

    test('loading with shuffle on plays the chosen track first', () {
      final q = QueueManager(random: Random(1))..setShuffle(true);
      q.loadTracks(_tracks('abcdef'), index: 4);
      expect(q.currentIndex, 0);
      expect(q.currentTrack?.id, 'e');
      q.setShuffle(false);
      expect(_ids(q), 'abcdef');
      expect(q.currentTrack?.id, 'e');
    });

    test('shuffle play turns shuffle on and keeps every track', () {
      final q = QueueManager(random: Random(3))
        ..loadTracks(_tracks('abcdef'), shuffle: true);
      expect(q.shuffleMode.value, isTrue);
      expect(q.currentIndex, 0);
      expect(q.length, 6);
    });

    test('lists are never shared or mutable', () {
      final q = _queue('abc');
      final before = q.tracks;
      q.addTrack(_t('d'));
      expect(_ids(q), 'abcd');
      expect(before.length, 3);
      expect(() => q.tracks.add(_t('z')), throwsUnsupportedError);
    });
  });
}
