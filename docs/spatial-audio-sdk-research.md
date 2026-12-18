# 耳机环绕：Steam Audio 与 OpenAL Soft 调研

核对日期：2026-12-18。**Steam Audio 可直接嵌入播放器做本地原型，但不建议把 Apache-2.0 的 SDK 链接进当前 `GPL-2.0-only` DSP 发布版。OpenAL Soft 适合需要多个可定位声源的场景；发布前要同时锁定库版本、HRTF 数据和分发方式。** [Valve C API][steam-start] · [OpenAL Loopback][al-loop] · [ASF 兼容性说明][asf-gpl] · [GNU 兼容性说明][gnu-compat]

## Steam Audio：直接处理 PCM

- **不需要 Steam 客户端或游戏引擎。** 选独立 C SDK 而非 Unity、Unreal、FMOD 或 Wwise 插件。Valve 的独立命令行示例读写 PCM：`iplContextCreate` → `iplHRTFCreate` → `iplBinauralEffectCreate` → 每块 `iplBinauralEffectApply`。宿主负责解码、轨迹和播放，SDK 写回处理后的 PCM。[官方示例][steam-start] · [SDK 下载][steam-downloads]
- **输入和输出。** `IPLAudioBuffer` 使用分平面 `float32` PCM，`numSamples` 是每声道样本数。双耳效果输入 1 或 2 声道、输出 2 声道，不可原地处理。HRTF 与效果使用相同的 `IPLAudioSettings`，卷积按创建时的固定 `frameSize` 读写。交错或变长回调需要拆合声道、攒块；尾块可补零，结束时按需取 `iplBinauralEffectGetTail`，跳转时重置状态。512/1024 是官方举例，不是仅有的块长；48 kHz 下 512 样本约 10.7 ms，是块时长而非端到端延迟。[PCM 定义][steam-buffer] · [双耳与尾音 API][steam-binaural] · [卷积实现][steam-blocks]
- **内置 HRTF 的采样率有限。** v4.8.1 内置数据头只列出 24000、44100、48000 Hz，加载器找不到精确匹配会初始化失败。原型可固定 48 kHz，由宿主处理其他输入率。自定义 SOFA 可从文件或内存加载，要求受限的 `SimpleFreeFieldHRIR`（例如单一 `Data.SamplingRate`）；SDK 加载时重采样的是 **HRIR 数据**，不是音乐 PCM。[内置数据][steam-default] · [查表实现][steam-rate] · [SOFA 文档][steam-guide] · [SOFA API][steam-hrtf-api]
- **位置和路线由宿主定义。** 按播放时间求圆周、螺旋或关键帧曲线上的位置；`iplCalculateRelativeDirection` 把声源坐标和听者位姿转成相对单位方向，每块提交一次。`NEAREST` 取最近测量方向，`BILINEAR` 在离散方向间插值、CPU 开销更高；它们不负责轨迹本身的时间插值。每个声源有独立效果状态。仅做环绕无需场景；距离衰减、遮挡、反射、传播路径是独立模型或仿真，不由纯方向接口计算。[方向 API][steam-direction] · [双耳参数][steam-binaural] · [传播仿真][steam-guide]
- **整首立体声当作一个点会丢失原声像。** 一个 `IPLBinauralEffect` 只接收一个方向；`spatialBlend = 1` 时立体声先等权下混。要保留 L/R 差异，可将其当作两个虚拟扬声器分别定位、渲染再混合；固定布局可用 `IPLVirtualSurroundEffect`。这不会从立体声成品中恢复独立人声或乐器。[立体声实现][steam-stereo] · [虚拟扬声器 API][steam-virtual]

### 发布包与许可

- **平台产物。** v4.8.1 SDK ZIP 内，Windows x86/x64 是 `phonon.dll`（附 `phonon.lib`），Linux x86/x64 是 `libphonon.so`，macOS 的 `libphonon.dylib` 含 Intel x86_64 和 Apple Silicon arm64。Android 是 `armeabi-v7a`、`arm64-v8a`、`x86`、`x86_64` 的 `libphonon.so`（文档基线 Android 5.0/API 21）；v4.7.0 公告增加 16 KB 页支持，最终 APK/AAB 仍需验证。iOS 是 iOS 11+ 真机 arm64 静态 `libphonon.a`，须在 iOS 构建时链接，不按 Android `.so` 的方式装载，也不是带模拟器切片的 XCFramework。[发布与 SDK ZIP][steam-release] · [平台表][steam-start] · [iOS 工具链][steam-ios] · [16 KB 发布说明][steam-android]
- **代码、依赖和数据分别看。** Valve 代码为 Apache-2.0；SDK ZIP 有 `THIRDPARTY.md`。按构建核对具体依赖，如 Intel IPP 的单独二进制条款、PFFFT/FFTS、MySOFA、Embree 和 GPU 组件。最小构建可关闭可选加速和场景后端，不改变 Valve 代码许可。内置 CIPIC 数据允许商业等用途，复制时须保留已有版权声明，另有商业使用致谢请求。外部 SOFA 数据按各自授权核对。[Valve LICENSE][steam-license] · [第三方与 CIPIC 声明][steam-thirdparty] · [构建说明][steam-build]
- **当前 DSP 的分发门槛。** [DSP 清单](../packages/bloomee_dsp/Cargo.toml#L5) 标为 `GPL-2.0-only`。FSF 判定 Apache-2.0 与 GPLv2 不兼容（与 GPLv3 兼容），Apache 基金会也记录了这一点。改为动态加载、另放一个 `.so` 或标成可选插件，不等于可分发组合程序；单纯聚合须按实际集成判断。`-only` 也不是 `-or-later`。本地不分发的试听原型与正式发布是两件事。[ASF][asf-gpl] · [GNU 许可证列表][gnu-compat] · [GNU GPL FAQ][gnu-aggregation]

## OpenAL Soft：Loopback 回读渲染结果，不捕获系统声音

- **流式输入、按需拉取。** 用 `alcLoopbackOpenDeviceSOFT` 创建设备，context 指定 `ALC_STEREO_SOFT`、`ALC_FLOAT_SOFT` 和输出频率；用 `alcIsRenderFormatSupportedSOFT` 查格式、`ALC_HRTF_SOFT` 请求 HRTF、`ALC_HRTF_STATUS_SOFT` 确认实际启用。用 `alBufferData` 提交 PCM（可用 `AL_EXT_FLOAT32`）与输入率，再 `alSourceQueueBuffers` 入队并回收 `AL_BUFFERS_PROCESSED`。`alcRenderSamplesSOFT` 按调用方给定帧数写出交错 PCM、推进渲染，不开物理输出。相较直接 PCM 效果，需要多管理声源队列、欠载与 seek；好处是有多声源混音。[Loopback 规范][al-loop] · [HRTF 协商][al-hrtf] · [流式示例][al-stream]
- **单声道可定位，立体声默认不随位置移动。** 更新 `AL_POSITION` 可走自定义轨迹。`AL_SOFT_source_spatialize` 默认 `AL_AUTO_SOFT`，只对单声道按位置空间化；对非零距离的立体声声源强制 `AL_TRUE`，会下混到同一位置。保留 L/R 差异可用两个单声道虚拟扬声器；听感对比应检查距离衰减和 Doppler。[OpenAL 规范][al-core] · [空间化扩展][al-spatialize]
- **LGPL 库与随包数据分开核对。** 库代码是 LGPL v2 或更新版，按适用条款落实声明、对应源码及可重链接等义务；LGPL v2 §3 也有对给定副本改用 GPLv2 的选项。稳定版 **1.25.2** 的默认数据来自 MIT Media Lab 的 KEMAR，数据授权要求科研或商业使用时注明 Bill Gardner 和 Keith Martin，并非 MIT 软件许可证。`master` 自 `cb3c3f3` 起改用 **SADIE II D1（Apache-2.0）**。若要排除该默认数据，须看 `ALSOFT_EMBED_HRTF_DATA` 和 `ALSOFT_INSTALL_HRTF_DATA` 两项，再复核实际产物及替换数据；不能据 LGPL 库许可推断任一组合可发布。[库许可][al-copying] · [1.25.2 数据说明][al-kemar] · [MIT 授权][mit-kemar] · [变更提交][al-switch] · [主分支许可][al-master] · [York 数据授权][sadie-license] · [构建开关][al-build]

**建议：** 先用 Steam Audio 做单声道绕行的本地参考，再对比等响度的原立体声和双虚拟扬声器。正式发布先过代码与数据的许可审查；只有确实需要多声源混音时，再评估锁定版本和数据的 OpenAL Soft。本次核对了上游规范、源码、Steam Audio 发布包目录和许可声明及 Apple 二进制头；未接入播放器、跨平台构建、试听、测延迟或做完整分发合规审计。

[steam-start]: https://valvesoftware.github.io/steam-audio/doc/capi/getting-started.html
[steam-downloads]: https://valvesoftware.github.io/steam-audio/downloads.html
[steam-buffer]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/src/core/phonon.h#L1266-L1310
[steam-binaural]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/src/core/phonon.h#L1563-L1677
[steam-blocks]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/src/core/overlap_add_convolution_effect.cpp#L27-L105
[steam-default]: https://raw.githubusercontent.com/ValveSoftware/steam-audio/v4.8.1/core/src/core/cipic_124.inl
[steam-rate]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/src/core/hrtf_map.cpp#L276-L313
[steam-guide]: https://valvesoftware.github.io/steam-audio/doc/capi/guide.html
[steam-hrtf-api]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/src/core/phonon.h#L1379-L1438
[steam-direction]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/src/core/phonon.h#L274-L287
[steam-stereo]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/src/core/binaural_effect.cpp#L47-L107
[steam-virtual]: https://valvesoftware.github.io/steam-audio/doc/capi/virtual-surround-effect.html
[steam-release]: https://github.com/ValveSoftware/steam-audio/releases/tag/v4.8.1
[steam-ios]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/build/toolchain_ios.cmake
[steam-android]: https://github.com/ValveSoftware/steam-audio/releases/tag/v4.7.0
[steam-license]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/LICENSE.md
[steam-thirdparty]: https://github.com/ValveSoftware/steam-audio/blob/v4.8.1/core/THIRDPARTY.md
[steam-build]: https://valvesoftware.github.io/steam-audio/doc/capi/build-instructions.html
[asf-gpl]: https://www.apache.org/licenses/GPL-compatibility.html
[gnu-compat]: https://www.gnu.org/licenses/license-list.html#apache2
[gnu-aggregation]: https://www.gnu.org/licenses/gpl-faq.html#MereAggregation
[al-loop]: https://openal-soft.org/openal-extensions/SOFT_loopback.txt
[al-hrtf]: https://openal-soft.org/openal-extensions/SOFT_HRTF.txt
[al-stream]: https://github.com/kcat/openal-soft/blob/1.25.2/examples/alstream.c
[al-core]: https://www.openal.org/documentation/openal-1.1-specification.pdf
[al-spatialize]: https://openal-soft.org/openal-extensions/SOFT_source_spatialize.txt
[al-copying]: https://github.com/kcat/openal-soft/blob/1.25.2/COPYING
[al-kemar]: https://github.com/kcat/openal-soft/blob/1.25.2/docs/hrtf.txt
[mit-kemar]: https://sound.media.mit.edu/resources/KEMAR.html
[al-switch]: https://github.com/kcat/openal-soft/commit/cb3c3f34bc286fba888fe89544c93a36eb5704d7
[al-master]: https://github.com/kcat/openal-soft/blob/10b2dcae3f8bf8f5c4f1d35632ba5e5544e9c138/README.md#license
[sadie-license]: https://www.york.ac.uk/sadie-project/database.html
[al-build]: https://github.com/kcat/openal-soft/blob/10b2dcae3f8bf8f5c4f1d35632ba5e5544e9c138/CMakeLists.txt
