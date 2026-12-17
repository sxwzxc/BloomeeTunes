# 独立 PCM DSP：RootlessJamesDSP 上游调研

核对日期：2026-12-17。**建议自己维护 PCM 接口和各平台构建产物，优先复用单项效果。只有需要 JamesDSP 的具体预设或处理链时，才评估移植 `libjamesdsp`；不迁移 RootlessJamesDSP 应用。**

## RootlessJamesDSP 是什么

- **免 root 是 Android 捕获后重播，不是系统效果插件。** Android 10 起的 `AudioPlaybackCapture` 受 `RECORD_AUDIO`、用户授予的 `MediaProjection`、同一用户配置文件及来源捕获策略约束。应用用 `AudioRecord` 读立体声 PCM，经本地 JNI 引擎处理 `int16` 或 `float32`，再用 `AudioTrack` 播出。拒绝捕获的来源不会被处理；上游也报告额外延迟和与部分系统效果应用冲突。[Android 捕获限制][android-capture] · [捕获/重播循环][rootless-loop] · [JNI PCM 入口][rootless-jni] · [应用限制][rootless-readme]
- **root 模式是另一套 Android 接入。** 应用按 audio session 通过 `AudioEffect` 控制已安装的 JamesDSP 插件，插件再调用 JamesDSP 核心处理 PCM。捕获服务、系统效果会话和 JNI 都是接入层，不是混响或空间化算法。Rootless 应用仓库 `LICENSE` 是 GPL v3 文本；Android CMake 分开构建共享库目标 `jamesdsp` 和 JNI 桥 `jamesdsp-wrapper`，后者还链接 IR 工具箱及日志桥。现成 Android `.so` 不是跨平台 SDK。[root 模式说明][root-build] · [会话控制][root-remote] · [设备插件源码][android-plugin] · [应用 LICENSE][rootless-license] · [CMake][rootless-cmake] · [JNI 桥构建][rootless-wrapper]

## JamesDSP 核心：能移植，不是现成 SDK

- **可复用层在 `Main/libjamesdsp/jni/jamesdsp/jdsp`。** `JamesDSPInit` / `JamesDSPFree` 管理效果状态；`processFloatMultiplexd` 和 `processFloatDeinterleaved` 分别处理交错和分平面的立体声 PCM，输入输出帧数相同。实际算法包括 Progenitor 2 IIR 混响、立体声扩宽、BS2B 串音处理、固定 HRTF 卷积，以及支持真立体声 IR 的分段卷积。扩宽和固定双耳滤波不等于带头部跟踪的三维声源渲染；这组 PCM 处理入口也不是保音高变速器。[作者 README][james-readme] · [PCM 接口][james-header] · [控制器][james-controller] · [HRTF 串音实现][james-crossfeed]
- **已有移植证据，不等于各平台可直接发包。** Rootless 锁定 `ThePBone/JamesDSPManager` 扩展分支的子模块提交 `1b9f89d`；JDSP4Linux 从同一分支拉入 subtree，并用 qmake 构建静态库。作者仓库另有 Windows CLI 的 VS 工程，目标是应用，不是发布用的通用 DLL。整核包含 EEL2、FFT/卷积、libsamplerate、滤波设计和线程适配；移植还要核对全局初始化、锁和平台日志。Qt/PipeWire 是 Linux 宿主的构建依赖，不必把整个宿主带进 PCM 核心。[子模块配置][rootless-submodules] · [锁定源码][rootless-core] · [Linux subtree 来源][linux-subtree] · [静态库构建][linux-build] · [Linux 宿主构建][linux-host] · [Windows CLI 工程][windows-cli]
- **许可按版本、文件和数据核对。** JamesDSP 作者仓库与 Rootless 锁定 fork 的 `Main/LICENSE` 均为 GPL v2 文本。EEL2 有独立声明，随附 libsamplerate 源文件标注 BSD-2-Clause。JamesDSP 的 `reverb.c` 标注 MIT，并指向 Sean Connelly 的 `sndfilter`；原作者当前这份源码标注 0BSD，不能把两份代码视为同一个授权快照。尚未完成 HRTF/IR 与预设数据的来源盘点，也不从单文件标注推导整包或链接方式的分发结论。[作者 LICENSE][james-license] · [fork LICENSE][fork-license] · [EEL2 声明][eel-license] · [libsamplerate 声明][resampler-license] · [JamesDSP 混响文件头][james-reverb] · [sndfilter 混响源码][sndfilter-reverb] · [内置数据][james-blobs]

## 两个候选与取舍

| 候选 | 能力与代价 |
| --- | --- |
| **OpenAL Soft：混响 + 空间渲染** | 原生跨平台库；`ALC_SOFT_loopback` 把渲染结果写回调用方 PCM 缓冲，无需物理输出设备；EFX 提供 Reverb/EAX Reverb，HRTF 扩展提供耳机定位。它使用声源、监听者和混音上下文，不是原位立体声滤镜：多声道默认不做声源空间定位，强制空间化涉及下混。若目标是给完整立体声音乐加房间感，先确认声道行为，不把 HRTF 当成立体声扩宽的替代。上游标注 LGPL v2 或更新版本。[项目与许可][openal-readme] · [Loopback][openal-loop] · [EFX][openal-efx] · [HRTF][openal-hrtf] · [多声道空间化][openal-spatialize] |
| **Signalsmith Stretch：保音高变速** | C++11 头文件库；保持转调因子为 1，按不同输入/输出帧数拉伸时间，不是重采样变速。需处理输入/输出延迟和尾部 `flush`；作者建议在约 0.75 至 1.5 倍范围追求较好音质。Stretch 为 MIT，所读 CMake 默认拉取的 FFT/STFT 依赖 Signalsmith Linear `0.6.6` 也为 MIT。[接口和延迟][stretch-readme] · [Stretch 许可][stretch-license] · [依赖版本][stretch-cmake] · [Linear 许可][linear-license] |

**落点：** 只要混响或轻量耳机空间感，先按单项挑选并验证算法。若只看中 JamesDSP 的混响，可先比较原作者实现与 JamesDSP 预设的声音差异；确需复刻整套 JamesDSP 音色时，再锁定核心版本、核对所含代码和数据，并用自己维护的 PCM 接口封装为各平台独立产物。独立产物是交付形式，不证明许可兼容，也不意味着各平台共享同一个二进制。保音高变速独立评估，因为它会改变帧数。本次只核对源码和文档，未实测目标平台编译、实时开销、延迟或音质一致性。

[android-capture]: https://developer.android.com/media/platform/av-capture#capture-audio
[rootless-loop]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/app/src/main/java/me/timschneeberger/rootlessjamesdsp/service/RootlessAudioProcessorService.kt#L528-L537
[rootless-jni]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/app/src/main/cpp/libjamesdsp-wrapper/JamesDspWrapper.cpp#L301-L324
[rootless-readme]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/README.md#limitations
[root-build]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/BUILD_ROOT.md
[root-remote]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/app/src/main/java/me/timschneeberger/rootlessjamesdsp/interop/JamesDspRemoteEngine.kt#L73-L85
[android-plugin]: https://github.com/james34602/JamesDSPManager/blob/5aed6a4a9a4cb109e2d8246e103bb1578cb83cfb/Main/libjamesdsp/jni/jamesdsp/jamesdsp.c#L782-L809
[rootless-license]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/LICENSE
[rootless-cmake]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/app/src/main/cpp/CMakeLists.txt
[rootless-wrapper]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/app/src/main/cpp/libjamesdsp-wrapper/CMakeLists.txt
[rootless-submodules]: https://github.com/timschneeb/RootlessJamesDSP/blob/adf8180cbb62b7dc9c84387f425b07c98ec1d3a0/.gitmodules
[rootless-core]: https://github.com/ThePBone/JamesDSPManager/tree/1b9f89dbd4b332a07724beb41d58bc2ffcb05395/Main/libjamesdsp/jni/jamesdsp/jdsp
[james-readme]: https://github.com/james34602/JamesDSPManager/blob/5aed6a4a9a4cb109e2d8246e103bb1578cb83cfb/README.md
[james-header]: https://github.com/james34602/JamesDSPManager/blob/5aed6a4a9a4cb109e2d8246e103bb1578cb83cfb/Main/libjamesdsp/jni/jamesdsp/jdsp/jdsp_header.h
[james-controller]: https://github.com/james34602/JamesDSPManager/blob/5aed6a4a9a4cb109e2d8246e103bb1578cb83cfb/Main/libjamesdsp/jni/jamesdsp/jdsp/jdspController.c
[james-crossfeed]: https://github.com/james34602/JamesDSPManager/blob/5aed6a4a9a4cb109e2d8246e103bb1578cb83cfb/Main/libjamesdsp/jni/jamesdsp/jdsp/Effects/crossfeed.c
[linux-subtree]: https://github.com/Audio4Linux/JDSP4Linux/blob/3b92457078f4b3943393b392d9f321dfda2424f8/libjamesdsp/update_subtree.sh
[linux-build]: https://github.com/Audio4Linux/JDSP4Linux/blob/3b92457078f4b3943393b392d9f321dfda2424f8/libjamesdsp/libjamesdsp.pro
[linux-host]: https://github.com/Audio4Linux/JDSP4Linux/blob/3b92457078f4b3943393b392d9f321dfda2424f8/BUILD.md
[windows-cli]: https://github.com/james34602/JamesDSPManager/blob/5aed6a4a9a4cb109e2d8246e103bb1578cb83cfb/Main/CLI/JamesDSPLib.vcxproj#L152-L177
[james-license]: https://github.com/james34602/JamesDSPManager/blob/5aed6a4a9a4cb109e2d8246e103bb1578cb83cfb/Main/LICENSE
[fork-license]: https://github.com/ThePBone/JamesDSPManager/blob/1b9f89dbd4b332a07724beb41d58bc2ffcb05395/Main/LICENSE
[eel-license]: https://github.com/ThePBone/JamesDSPManager/blob/1b9f89dbd4b332a07724beb41d58bc2ffcb05395/Main/libjamesdsp/jni/jamesdsp/jdsp/Effects/eel2/nseel-compiler.c#L1-L19
[resampler-license]: https://github.com/ThePBone/JamesDSPManager/blob/1b9f89dbd4b332a07724beb41d58bc2ffcb05395/Main/libjamesdsp/jni/jamesdsp/jdsp/Effects/eel2/numericSys/libsamplerate/samplerate.c#L1-L7
[james-reverb]: https://github.com/james34602/JamesDSPManager/blob/5aed6a4a9a4cb109e2d8246e103bb1578cb83cfb/Main/libjamesdsp/jni/jamesdsp/jdsp/Effects/reverb.c#L1-L12
[sndfilter-reverb]: https://github.com/velipso/sndfilter/blob/1e45029cc5eae2ad12dc7ca1e06c59693482ff90/src/reverb.h#L1-L10
[james-blobs]: https://github.com/ThePBone/JamesDSPManager/blob/1b9f89dbd4b332a07724beb41d58bc2ffcb05395/Main/libjamesdsp/jni/jamesdsp/jdsp/binaryBlobs.c
[openal-readme]: https://github.com/kcat/openal-soft/blob/10b2dcae3f8bf8f5c4f1d35632ba5e5544e9c138/README.md
[openal-loop]: https://openal-soft.org/openal-extensions/SOFT_loopback.txt
[openal-efx]: https://github.com/kcat/openal-soft/blob/10b2dcae3f8bf8f5c4f1d35632ba5e5544e9c138/include/AL/efx.h
[openal-hrtf]: https://openal-soft.org/openal-extensions/SOFT_HRTF.txt
[openal-spatialize]: https://openal-soft.org/openal-extensions/SOFT_source_spatialize.txt
[stretch-readme]: https://github.com/Signalsmith-Audio/signalsmith-stretch/blob/88061fd4eda56a2353c5d65c74aa3f4ccf76f9da/README.md
[stretch-license]: https://github.com/Signalsmith-Audio/signalsmith-stretch/blob/88061fd4eda56a2353c5d65c74aa3f4ccf76f9da/LICENSE.txt
[stretch-cmake]: https://github.com/Signalsmith-Audio/signalsmith-stretch/blob/88061fd4eda56a2353c5d65c74aa3f4ccf76f9da/CMakeLists.txt
[linear-license]: https://github.com/Signalsmith-Audio/linear/blob/0.6.6/LICENSE.txt
