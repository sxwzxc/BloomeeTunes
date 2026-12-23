import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/services/library_tools/local_song_order.dart';

extension SongLibraryLabels on AppLocalizations {
  bool get _zh => localeName.startsWith('zh');

  String get songSort => _zh ? '排序' : 'Sort';
  String songSortBy(LocalSongSort by) => switch (by) {
        LocalSongSort.modified => _zh ? '修改时间' : 'Date modified',
        LocalSongSort.title => _zh ? '歌曲名' : 'Song title',
        LocalSongSort.fileName => _zh ? '文件名' : 'Filename',
        LocalSongSort.artist => _zh ? '作者' : 'Artist',
        LocalSongSort.playCount => _zh ? '播放次数' : 'Play count',
        LocalSongSort.custom => _zh ? '自定义排序' : 'Custom order',
      };
  String get songSortAscending => _zh ? '正序' : 'Ascending';
  String get songSortDescending => _zh ? '倒序' : 'Descending';
  String get songEditOrder => _zh ? '编辑自定义顺序' : 'Edit custom order';
  String get songOrderFailed => _zh ? '无法保存排序。' : 'Could not save the order.';
  String get songMoveUp => _zh ? '上移' : 'Move up';
  String get songMoveDown => _zh ? '下移' : 'Move down';
  String get songReorder => _zh ? '调整位置' : 'Move';
  String get songSaveOrder => _zh ? '保存顺序' : 'Save order';
  String get songJumpToLetter => _zh ? '跳到字母' : 'Jump to letter';

  String get playbackStats => _zh ? '播放统计' : 'Playback stats';
  String get playbackStatsEmpty => _zh ? '暂无播放记录' : 'No plays recorded';
  String get playbackStatsUnavailable =>
      _zh ? '无法读取播放统计。' : 'Could not load playback stats.';
  String get playbackStatsRetry => _zh ? '重试' : 'Retry';
  String get playbackStatsTotalPlays => _zh ? '播放总次数' : 'Total plays';
  String get playbackStatsShuffled => _zh ? '随机到的次数' : 'Shuffled plays';
  String get playbackStatsCompleted => _zh ? '完整播放的次数' : 'Completed plays';
  String get playbackStatsSelected => _zh ? '主动播放的次数' : 'Direct plays';
  String get playbackStatsSkipped => _zh ? '播放后跳过的次数' : 'Skipped plays';
  String get playbackStatsDuration => _zh ? '播放总时长' : 'Total listening time';
  String get playbackStatsShare => _zh ? '播放次数占比' : 'Share of plays';
  String playbackStatsPlays(String count) =>
      _zh ? '播放 $count 次' : 'Plays: $count';
}
