import 'package:Bloomee/l10n/app_localizations.dart';

extension DesktopLabels on AppLocalizations {
  bool get _zh => localeName.startsWith('zh');

  String get audioOutputTitle => _zh ? '音频输出' : 'Audio output';
  String get audioOutputDevice => _zh ? '输出设备' : 'Playback device';
  String get audioOutputDefault => _zh ? '系统默认' : 'System default';
  String get audioOutputExclusive => _zh ? 'WASAPI 独占' : 'WASAPI exclusive';
  String get audioOutputExclusiveSummary => _zh
      ? '独占时关闭双播放器预载和交叉淡化。'
      : 'Exclusive playback disables preloading and crossfade.';
  String get audioOutputStop => _zh ? '停止播放以更改模式' : 'Stop playback to change mode';
  String get audioOutputRate => _zh ? '请求输出采样率' : 'Requested sample rate';
  String get audioOutputFormat => _zh ? '请求输出格式' : 'Requested sample format';
  String get audioOutputBuffer => _zh ? '音频缓冲' : 'Audio buffer';
  String get audioOutputLink => _zh ? '当前输出' : 'Current output';
  String get audioOutputBypass => _zh ? '旁路播放处理' : 'Bypass playback processing';
  String get audioOutputBypassSummary => _zh
      ? '跳过音效、变速、增益补偿与淡化，不保证逐位传输。'
      : 'Skips effects, speed changes, ReplayGain and crossfade. Does not guarantee bit-perfect audio.';
  String audioOutputGain(String mode) => switch (mode) {
    'track' => _zh ? '按曲目' : 'Track',
    'album' => _zh ? '按专辑' : 'Album',
    _ => desktopOff,
  };
  String get audioOutputUnavailable => _zh ? '当前运行库不支持音频输出设置。' : 'Audio output settings are unavailable.';
  String get audioOutputRejected => _zh ? '无法更改音频输出。' : 'Could not change audio output.';
  String get playbackResumeTitle => _zh ? '恢复播放状态' : 'Restore playback state';
  String get playbackRememberPosition => _zh ? '记住播放位置' : 'Remember playback position';
  String get playbackRememberVolume => _zh ? '记住音量与静音' : 'Remember volume and mute';
  String get playerVolume => _zh ? '音量' : 'Volume';
  String playbackRetry(int? attempt, int? limit) => _zh
      ? '播放失败，正在重试（$attempt/$limit）'
      : 'Playback failed. Retrying ($attempt/$limit).';
  String playbackSkipped(String? title) => _zh
      ? '无法播放「${title ?? ''}」，已跳过。'
      : 'Could not play "${title ?? ''}". Skipping.';
  String get playbackStopped => _zh
      ? '连续多首曲目无法播放，已停止播放。'
      : 'Playback stopped after several tracks could not be opened.';
  String get playbackFocusDenied => _zh ? '无法取得音频焦点。' : 'Could not obtain audio focus.';
  String get playbackSessionWriteFailed => _zh ? '无法保存播放状态。' : 'Could not save playback state.';

  String get desktopOpenAudio => _zh ? '打开音频文件' : 'Open audio files';
  String get desktopOpenedFiles => _zh ? '打开的文件' : 'Opened files';
  String get desktopImportPlaylist => _zh ? '导入 M3U 或 CUE' : 'Import M3U or CUE';
  String get desktopExportPlaylist => _zh ? '导出为 M3U8' : 'Export as M3U8';
  String get desktopRevealTrack => _zh ? '在文件资源管理器中显示' : 'Show in File Explorer';
  String get desktopRelinkTrack => _zh ? '重新关联音频文件' : 'Relink audio file';
  String get desktopHideTrack => _zh ? '从本地曲库隐藏' : 'Hide from local library';
  String get desktopRecycleTrack => _zh ? '移入回收站' : 'Move to Recycle Bin';
  String get desktopNoAudio => _zh ? '未找到可用的本地音频。' : 'No available local audio found.';
  String get desktopFileFailed => _zh ? '无法完成文件操作。' : 'Could not complete the file operation.';
  String get desktopFileTools => _zh ? '文件工具' : 'File tools';
  String get desktopWatchFolders => _zh ? '监视音乐目录的变化' : 'Watch music folders for changes';
  String get desktopStemExportBatch => _zh ? '批量导出已完成的 FLAC' : 'Export all ready FLAC files';
  String desktopStemExported(int saved, int failed) => _zh ? '已导出 $saved 个；失败 $failed 个。' : '$saved exported; $failed failed.';
  String desktopScanCount(int count) => _zh ? '已检查 $count 个文件' : '$count files checked';
  String get desktopRenameFile => _zh ? '重命名文件' : 'Rename file';
  String get desktopFileName => _zh ? '文件名' : 'Filename';
  String get desktopFlacTags => _zh ? '支持不超过 256 MiB 的 FLAC。' : 'FLAC files up to 256 MiB.';
  String desktopEditTags(int count) => _zh ? '编辑 $count 个文件的标签' : 'Edit tags for $count file(s)';
  String desktopTagsSaved(int saved, int failed) => _zh ? '已保存 $saved 个；失败 $failed 个。' : '$saved saved; $failed failed.';
  String desktopPlaylistImported(String name, int count) => _zh
      ? '已导入「$name」（$count 首）' : 'Imported "$name" ($count tracks).';
  String desktopPlaylistExported(int count) => _zh ? '已导出 $count 首本地曲目。' : 'Exported $count local tracks.';
  String get desktopUpdateStore => _zh ? '此安装由应用商店或软件包更新。' : 'Updates are managed by your store or package installer.';
  String get desktopUpdateUnconfigured => _zh ? '此版本未配置发布仓库。' : 'No release repository is configured for this build.';
  String get desktopUpdateFailed => _zh ? '无法检查更新。' : 'Could not check for updates.';
  String get desktopUpdatePreview => _zh ? '有新的预览版本' : 'New preview release available';
  String get desktopOff => _zh ? '关闭' : 'Off';
  String get desktopAlwaysOnTop => _zh ? '主窗口置顶' : 'Keep main window on top';
  String get desktopMinimizeToTray => _zh ? '最小化到托盘' : 'Minimize to tray';
  String get desktopStartup => _zh ? '登录 Windows 时启动' : 'Start at Windows sign-in';
  String get desktopStartupTray => _zh ? '在托盘启动' : 'Start in tray';
  String get desktopHotkeys => _zh ? '全局快捷键' : 'Global shortcuts';
  String get desktopHotkeyConflict => _zh ? '快捷键已被占用，请更换按键。' : 'That shortcut is in use. Choose a different key.';
  String get desktopWindowFailed => _zh ? '无法应用此窗口设置。' : 'Could not apply this window setting.';
  String get desktopSurfacesTitle => _zh ? '独立窗口' : 'Auxiliary windows';
  String get desktopLyricsLock => _zh ? '锁定歌词窗口位置' : 'Lock lyrics window';
  String get desktopLyricsClickThrough => _zh ? '歌词窗口鼠标穿透' : 'Click through lyrics window';
  String get desktopStageMonitor => _zh ? '舞台显示器' : 'Stage display';
  String get desktopStageCurrentMonitor => _zh ? '跟随主窗口' : 'Follow main window';
  String desktopDisplay(int number) => _zh ? '显示器 $number' : 'Display $number';
  String get desktopStageFullscreen => _zh ? '全屏舞台' : 'Fullscreen stage';
  String get desktopMusicTools => _zh ? '曲库管理' : 'Music library tools';
  String get desktopAudioPresets => _zh ? '音效预设' : 'Audio presets';
  String get desktopPresetCapture => _zh ? '保存当前音效' : 'Save current effects';
  String get desktopPresetName => _zh ? '预设名称' : 'Preset name';
  String get desktopPresetReplace => _zh ? '覆盖同名预设？' : 'Replace the existing preset?';
  String get desktopPresetFailed => _zh ? '无法处理音效预设。' : 'Could not process the audio preset.';
  String get desktopPresetEmpty => _zh ? '还没有保存的预设。' : 'No saved presets.';
  String get desktopPresetApply => _zh ? '应用预设' : 'Apply preset';
  String desktopPresetApplied(String name) => _zh ? '已应用「$name」' : 'Applied "$name".';
  String get desktopSmartLists => _zh ? '智能列表' : 'Smart lists';
  String get desktopSaveSmartList => _zh ? '保存为智能列表' : 'Save smart list';
  String get desktopDuplicates => _zh ? '查找相同文件' : 'Find identical files';
  String get desktopClearFilters => _zh ? '清除全部筛选' : 'Clear all filters';
  String get desktopClearFilter => _zh ? '不限' : 'Any';
  String get desktopUnknown => _zh ? '未知' : 'Unknown';
  String get desktopSort => _zh ? '排序' : 'Sort';
  String get desktopSortDirection => _zh ? '反转排序' : 'Reverse sort';
  String get desktopSelectResults => _zh ? '全选或取消选择' : 'Select or deselect results';
  String desktopCatalogSummary(int tracks, int artists, int albums, int folders, int minutes, int selection) => _zh
      ? '$tracks 首 · $artists 位艺人 · $albums 张专辑 · $folders 个目录 · $minutes 分钟 · 已选 $selection'
      : '$tracks tracks · $artists artists · $albums albums · $folders folders · $minutes min · $selection selected';
  String desktopLibraryField(String field) => switch (field) {
    'artist' => _zh ? '艺人' : 'Artist',
    'album' => _zh ? '专辑' : 'Album',
    'year' => _zh ? '年份' : 'Year',
    'genre' => _zh ? '流派' : 'Genre',
    'folder' => _zh ? '目录' : 'Folder',
    'path' => _zh ? '路径' : 'Path',
    'duration' => _zh ? '时长' : 'Duration',
    _ => _zh ? '标题' : 'Title',
  };
  String desktopAction(String action) => switch (action) {
    'playPause' => '$trayPlay / $trayPause',
    'previous' => trayPrevious,
    'next' => trayNext,
    'show' => trayShowWindow,
    'stop' => _zh ? '停止播放' : 'Stop playback',
    'mute' => _zh ? '切换静音' : 'Toggle mute',
    'volumeUp' => _zh ? '提高音量' : 'Volume up',
    'volumeDown' => _zh ? '降低音量' : 'Volume down',
    'like' => _zh ? '切换收藏' : 'Toggle favorite',
    'lyrics' => _zh ? '悬浮歌词' : 'Floating lyrics',
    'mini' => _zh ? '迷你播放器' : 'Mini player',
    'stage' => visualizerStage,
    _ => action,
  };
}
