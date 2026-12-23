# AsterTune 手机性能与能耗测量

本文只说明真机上如何采集和解读数据，不含实测结果。性能预算见 [performance-guide.md](performance-guide.md)，任务顺序、对照场景与验收见 [performance-rollout.md](performance-rollout.md)。

## 先区分诊断和版本比较

在真机上用 `flutter run --profile` 定位问题。比较版本时，在同一台手机上用相同配置的 release 包重复采集系统指标。不要拿 debug、模拟器或开启增强追踪的帧耗时与发布包比较。[Flutter 构建模式](https://docs.flutter.dev/testing/build-modes)中，移动端 release 关闭服务扩展；Android Studio 的[低开销分析](https://developer.android.com/studio/profile/)使用基于 release 的 `profileable` 包，与 Flutter 的 profile 模式不同。

随轨迹记录版本、机型、系统、采集工具和起止时刻。尽量固定曲目、缓存状态、网络、音量、音频输出路径和亮度，注明充电、低电量模式及发热情况。按时间标出切后台、锁屏、暂停和停止，避免把播放期间的工作与停止后残留的活动混在一起。[Apple 的比较方法](https://developer.apple.com/videos/play/wwdc2025/226/)也建议多次采集以识别环境波动。

## 从慢帧查到上屏

**Flutter 花了多久？** 在 [DevTools Performance](https://docs.flutter.dev/tools/devtools/performance) 选中异常帧，查看 Frame analysis 和 Timeline events。UI 柱高时查 Dart 执行、构建与布局；Raster 柱高时查引擎绘制、裁剪与图层合成。增强追踪本身可能拖慢帧，宜单独录制。[FrameTiming.totalSpan](https://api.flutter.dev/flutter/dart-ui/FrameTiming/totalSpan.html) 从垂直同步开始算到栅格结束，不包含后续系统呈现，不能当作用户看到画面的时间。

**画面是否按时更新？** 先圈出应连续变化的片段。[Android 自适应刷新率](https://source.android.com/docs/core/graphics/arr)和 [iPhone ProMotion](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays) 都可能改变显示节奏。结合当时的预期呈现时间和实际帧间隔判断；不能按面板最高刷新率或固定 16.7 ms 统计所有迟帧，也不要把静止画面没有新帧算成卡顿。

**Android。** 在 Android 12 及以上的 Perfetto 系统轨迹里，按图层名核对 [FrameTimeline](https://android.googlesource.com/platform/external/perfetto/%2B/master/docs/data-sources/frametimeline.md) 的 Expected 与 Actual。应用轨道反映完成绘制和提交的时间；沿关联线到 SurfaceFlinger 看合成与呈现，结合 Present Type、Jank Type 区分迟交和迟显。例如应用按时交帧而合成器晚了一拍，不能仅凭迟显就认定 Dart 执行过慢。

[Flutter 的 surface 模式](https://api.flutter.dev/javadoc/io/flutter/embedding/android/RenderMode.html)画到 `SurfaceView`。上述 FrameTimeline 文档将 `SurfaceView` 列为不支持；面向 Android View 的 [gfxinfo 与 Android vitals 慢帧统计](https://developer.android.com/google/play/vitals/render)也不能保证覆盖 Flutter 内容。看到宿主窗口的帧，不代表看到了歌词或封面的帧。

若缺少目标轨道，可借用 Android 游戏文档里的 [SurfaceFlinger 时间统计](https://developer.android.com/topic/performance/issues/slow-session)。在专用手机上，给 `adb shell dumpsys SurfaceFlinger --timestats` 追加 `-clear -enable` 清空旧统计并开始采集，结束时追加 `-dump` 导出，最后用 `-disable` 关闭。按 `layerName` 读取目标层的 `presentToPresent` 间隔直方图。它不保留逐帧顺序，无法单独还原变刷新率下的每帧期限；找不到目标层就标记缺测，不记零卡顿。

**iPhone。** 在 Instruments 用 [Hitches](https://developer.apple.com/documentation/xcode/understanding-hitches-in-your-app) 区分提交和渲染延迟。卡顿率的单位是每秒停顿的毫秒数，不是掉帧百分比。对 Metal 画面，用 [Game Performance 模板](https://developer.apple.com/documentation/xcode/analyzing-the-performance-of-your-metal-app/)的 Display 轨道查看画面停留时长和垂直同步事件，再对齐 GPU 活动与线程状态查原因。

## 后台播放与能耗归因

**Android 整机功耗。** 在 Android Studio 的 System Trace 中展开 [Power Profiler](https://developer.android.com/studio/profile/power-profiler)。官方列出的 ODPM 支持范围为 Android 10 及以上的 Pixel 6 及后续 Pixel，电源轨因机型而异。CPU、GPU、屏幕和无线网络各轨包含其他进程的消耗，不能全算给播放器。不支持时可记录设备能提供的剩余电荷量或瞬时电流；单点电流不能代表整段耗电。

**Android 唤醒。** 在采集前后读取 [adb shell dumpsys batterystats](https://developer.android.com/tools/dumpsys)，在同一统计周期内按包名、UID 和锁名取部分唤醒锁持有时长与次数的差值。用 `adb shell dumpsys alarm` 另查[唤醒闹钟](https://developer.android.com/topic/performance/issues/wakeup)。闹钟触发次数不等于全部系统唤醒次数，也不能说明 CPU 保持清醒多久。

在 [Background Task Inspector 或系统轨迹](https://developer.android.com/develop/background-work/background-tasks/awake/wakelock/debug-locally)中对齐锁的持有区间与暂停、停止时刻，再查仍未释放的锁由谁申请。[媒体 API 代持的锁](https://developer.android.com/develop/background-work/background-tasks/awake/wakelock/identify-wls#media)名称可带 `Audio` 前缀，归到调用应用名下，并不表明播放器代码直接申请了锁。[Android vitals](https://developer.android.com/google/play/vitals/excessive-wakelock?hl=zh-cn) 会豁免符合条件的音频锁，不代表播放不耗电。

**iPhone。** iOS 26 及以上可在 Instruments 的 [Power Profiler](https://developer.apple.com/documentation/xcode/measuring-your-app-s-power-use-with-power-profiler) 选中应用。选 `All Processes` 只能看到整机数据。整机读数是每小时消耗的电池容量比例，充电时显示为零；应用的 CPU、GPU、显示和网络影响是相对分数，只在同机比较，不换算成瓦数。

连接 Xcode 会使芯片保持清醒。观察睡眠与唤醒时断开 Xcode 和充电，在「设置 > 开发者 > Performance Trace」选 Power Profiler 和目标应用，从控制中心录制，再导回 Instruments。整机唤醒不能直接归因给播放器；可用 CPU Profiler 查找同段反复执行的函数，作为排查线索。发布后样本足够时，用 [Xcode Organizer 的 Battery Usage](https://developer.apple.com/documentation/xcode/analyzing-your-app-s-battery-use) 按版本查看前后台及音频等分类趋势，不替代单次真机轨迹。
