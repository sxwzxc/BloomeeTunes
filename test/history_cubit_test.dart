import 'dart:async';

import 'package:Bloomee/blocs/history/cubit/history_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:flutter_test/flutter_test.dart';

class _HistoryDao implements HistoryDAO {
  final ready = Completer<Stream<void>>();
  late final StreamController<void> changes =
      StreamController<void>(onListen: () => changes.add(null));
  final reads = <Completer<List<Track>>>[];

  @override
  Future<Stream<void>> watchHistory() => ready.future;

  @override
  Future<List<Track>> getHistory({int limit = 50}) {
    expect(limit, 0);
    final result = Completer<List<Track>>();
    reads.add(result);
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _drain() => Future<void>.delayed(Duration.zero);

void main() {
  test('history has one initial read and coalesces changes during a read',
      () async {
    final dao = _HistoryDao();
    final cubit = HistoryCubit(historyDao: dao);
    final states = <HistoryState>[];
    final subscription = cubit.stream.listen(states.add);
    addTearDown(() async {
      await subscription.cancel();
      await cubit.close();
      await dao.changes.close();
    });

    expect(dao.reads, isEmpty);
    dao.ready.complete(dao.changes.stream);
    await _drain();
    expect(dao.reads, hasLength(1));
    dao.reads.single.complete([]);
    await _drain();
    expect(states, hasLength(1));

    dao.changes.add(null);
    await _drain();
    expect(dao.reads, hasLength(2));
    dao.changes
      ..add(null)
      ..add(null)
      ..add(null);
    await _drain();
    expect(dao.reads, hasLength(2));
    dao.reads[1].complete([]);
    await _drain();
    expect(dao.reads, hasLength(3));
    expect(states, hasLength(1));
    dao.reads[2].complete([]);
    await _drain();
    expect(states, hasLength(2));
  });

  test('closing history before watcher is ready does not subscribe', () async {
    final dao = _HistoryDao();
    final cubit = HistoryCubit(historyDao: dao);
    await cubit.close();
    dao.ready.complete(dao.changes.stream);
    await _drain();
    expect(dao.changes.hasListener, isFalse);
    expect(dao.reads, isEmpty);
    // Drain the single-subscription test stream before closing it.
    final drain = dao.changes.stream.drain<void>();
    await dao.changes.close();
    await drain;
  });
}
