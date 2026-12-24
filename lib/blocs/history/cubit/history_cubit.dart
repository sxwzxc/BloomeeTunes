import 'dart:async';
import 'dart:developer';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:bloc/bloc.dart';

part 'history_state.dart';

/// Cubit for the full playback history screen.
///
/// Uses [HistoryDAO.getHistory] (no limit) to fetch all recorded plays.
class HistoryCubit extends Cubit<HistoryState> {
  final HistoryDAO _historyDao;
  StreamSubscription<void>? _watcher;
  bool _reading = false;
  bool _dirty = false;

  HistoryCubit({required HistoryDAO historyDao})
      : _historyDao = historyDao,
        super(const HistoryInitial()) {
    unawaited(_watchHistory());
  }

  Future<void> _watchHistory() async {
    try {
      final changes = await _historyDao.watchHistory();
      if (isClosed) return;
      // The watcher emits the initial refresh as well as changes.
      _watcher =
          changes.listen((_) => unawaited(_fetchHistory()), onError: _logError);
    } catch (error, stack) {
      _logError(error, stack);
    }
  }

  Future<void> _fetchHistory() async {
    _dirty = true;
    if (_reading || isClosed) return;
    _reading = true;
    try {
      do {
        _dirty = false;
        try {
          final tracks = await _historyDao.getHistory(limit: 0);
          if (!isClosed && !_dirty) emit(state.copyWith(tracks: tracks));
        } catch (error, stack) {
          _logError(error, stack);
        }
      } while (_dirty && !isClosed);
    } finally {
      _reading = false;
    }
  }

  void _logError(Object error, StackTrace stack) =>
      log('History refresh failed',
          name: 'HistoryCubit', error: error, stackTrace: stack);

  @override
  Future<void> close() async {
    final closed = super.close();
    await _watcher?.cancel();
    await closed;
  }
}
