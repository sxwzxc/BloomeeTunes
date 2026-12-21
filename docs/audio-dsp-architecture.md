# Bloomee DSP：自有音效内核

## 目的与现状

Bloomee 要处理自己播放的采样，不接管设备上的其他应用，也不调用系统均衡器、Dolby 或 Android `AudioEffect`。系统只提供设备输出和必要的媒体访问；可听见的音效由应用分发的代码生成。

参考项目的可迁移范围见 [RootlessJamesDSP 上游调研](audio-dsp-upstream-research.md)。

- `packages/bloomee_dsp` 是独立 Cargo 包，包含 JamesDSP Progenitor 2 混响、动态低音、时域压缩、声场宽度、BS2B 交叉反馈和 ViPER 音效组。原有混响的 C 算法随 Rust 包一起编译；全程不依赖 Flutter、解码器、文件或系统音效 API。
- DaisySP 与 Airwindows 的 [扩展音效库](audio-effect-catalog.md) 在同一个 PCM 内核中编译，使用 `-catalog1` 运行库。入口位于独立的「设置 → 音效设置」，可按音效库、类别和名称查找。
- 包可独立产出动态库和静态库。`include/bloomee_dsp.h` 定义 C 接口，不依赖播放器代码。
- C ABI 4 保留既有入口，`-bloomee-dsp4-viper3` 支持非线性过采样，`-bloomee-dsp4-viper2` 支持扩展 ViPER 参数。Android 和 iOS 正式工作流校验成品包含当前运行库；[Windows 构建](../packages/bloomee_mpv/README.md)通过 `BLOOMEE_MPV_RUNTIME_DIR` 使用同一套 DSP。原 `-bloomee-dsp4` 运行库继续收旧参数；标准运行库仍可播放、变速和使用原均衡器。

### JamesDSP 单项移植

混响保留原版早期反射、调制延迟网络和预设湿声。Bloomee 从混响网络只取湿声，再与原本的直达声相加；不因选择预设固定降低干声。自定义模式继续提供混响比例与房间大小。动态低音用降采样频谱选择增强中心和增益，启用时需要约 4 ms 前瞻。时域压缩使用 JamesDSP 的 16 频段 Gammatone 检测与双声道联动增益，界面提供统一的压缩强度与响应时间，不移植 STFT、小波或七点曲线编辑器。

声场宽度使用原版五频段滤波器组，范围 30–75，50 时直接旁通。交叉反馈移植原版 BS2B 弱、强两档，不包含依赖 HRTF 脉冲响应的四种空间预设。空间处理按「交叉反馈 → 宽度」依次执行，再进入混响。旧版的侧声扩散已移除，保留的 `differential` 参数只用于兼容旧调用，不再改变音频。

### ViPER 音效组

从 RootlessViPER4Android 的算法与参数设计移植到同一个 PCM 内核。ViPER 差分环绕对左右声道各自施加 0–50 ms 延时（默认 0 / 10 ms）；它是面向耳机的立体声效果，不生成离散多声道。ViPER 混响同 JamesDSP 混响分开，包含经典、板式、音乐厅、房间及两种柔和模型。ViPER 动态低音保留 19 个预设和手动参数。Cure+ 是耳机串馈，不提供校准的声压或听力保护。AnalogX 音色为独立模拟。

ViPER 音效组在旧有音效之后处理，各开关在保存设置中相互独立。峰值/软削波/ViPER Classic 限幅处于音效链尾，随后可选精细音量。详见[迁移覆盖表](viper-migration.md)、[第三方说明](../packages/bloomee_dsp/THIRD_PARTY.md)及[DSP 参数](../packages/bloomee_dsp/README.md)。

「非线性音效过采样」选择关闭、2× 或 4×。相邻的谐波生成、饱和和失真可共用一次升降采样，避免把混响、EQ、声场、动态检测或整条链一起加速。内部限制为 192 kHz：例如 48 kHz 选 4× 在 192 kHz 运算，96 kHz 选 4× 则降为 2×。输出采样率和帧数不变；每组 2×/4× 分别增加 32/48 个原采样率帧的群延迟。回声从反馈延迟中补偿这一延迟，太短时自动降档。输出软削波与 Maximizer 在降采样后仍保护样本峰值，后者原有的峰值检测过采样是独立选项。关闭时保留真空管原本的局部处理；旧运行库不接收新参数。

同一选项也适用于[部分 DaisySP 和 Airwindows 的失真、饱和与谐波效果](audio-effect-catalog.md#playback)。扩展音效架只升采样适合的连续音效；沿用原有的过采样、时间处理和刻意降采样效果不变。

## 模块分工

| 模块 | 负责 | 不负责 |
| --- | --- | --- |
| `bloomee_dsp` | 接收交错立体声 PCM；处理混响、低音、压缩和空间效果；维护每条通道的独立状态 | 解码、音频设备、Flutter、文件访问、队列与播放时钟 |
| 播放适配 | 取得 PCM；必要时转换声道；在每条播放通道持有一个 DSP 实例；控制改参、切歌、跳转、销毁 | 算法和参数实现 |
| 应用 | 展示预设、保存用户选择与当前速度、媒体会话、交叉淡化、歌词和触感同步 | 操作 PCM 缓冲或调用平台系统音效 |

接入顺序：`解码 → 全局前置增益 → 内置 EQ → 保音高变速 → 每条播放通道 Rust DSP → 原有音量/交叉淡化 → 设备输出`。全局前置增益用播放器自带的浮点 PCM 软件滤镜，只做 `-30` 到 `0 dB` 的衰减，`0 dB` 时不插入滤镜；它不改变主音量，也不同于 ViPER 参数 EQ 的内部前置增益。运行库没有该滤镜或走 iOS 的 AVPlayer 时保留设置但不应用。跳转或切歌时清理该通道的延迟线，不丢用户设置；交叉淡化期间两条通道各有独立状态，不能共享混响尾音。

可选的「32 位浮点处理」在解码之后、全局前置增益之前统一转为 Float32 PCM。这样即使没有开启前置增益，内置 EQ 也不会沿用解码器的整数格式并提前削波。该模式不改变音频设备的最终输出格式，不替代留余量和限幅；Rust 内部已有的 Float64 计算保留。iOS 的 AVPlayer 路径不提供此选项。

试听也必须使用相同内核，否则预设听起来会与实际播放不同。

变速先保留引擎现成实现，它改变音频样本数量并影响时钟，不与等长的 `process` 接口混在一起。将来要让变速也由自有模块管理，另设有输入/输出计数和延迟报告的流式变速接口；先验证定位、歌词、触感同步后再替换。

## 推荐接入路径

**保留 mpv 的传输和设备输出，独立构建一个带薄接入层的 libmpv。** 在原生音频滤镜阶段把 PCM 交给 `bloomee_dsp`，每条音频通道创建一个实例。播放器侧只传参数和生命周期事件。应用打包时消费匹配架构的运行库，不在运行时自行下载。启用 DSP 效果会把输入转换为双声道；全部关闭时不插入 Rust 滤镜，不改变原声的声道布局。

[libmpv 的公开 `stream_cb` 接口](https://github.com/mpv-player/mpv/blob/master/include/mpv/stream_cb.h) 提供的是媒体读取/寻址，不是解码后的实时 PCM 回调。因此使用固定版本的 mpv 原生音频滤镜，保留解码、输出、预载和后台播放由现有实现负责。运行中调整效果会重新配置滤镜链；暂不承诺参数切换完全无缝。

iOS `system` 媒体引用有单独的 AVPlayer 路径。没有拿到可供本应用处理的 PCM 时，保持现有播放和可用的倍速，明确禁用 DSP 效果。普通文件的原生播放路径可以随 Rust 接入层获得音效；系统音乐库仍需另行验证，不承诺绕过受保护内容的访问限制。

## 验证顺序

1. 独立构建内核，先用固定 PCM 测精确旁通、混响尾音、立体声响应、独立实例和清空状态；再做基于实际音乐的试听与峰值/延迟对比。
2. Windows 上用 `test_windows_pcm.py` 比对播放输出与独立内核的结果，再用 `playback_audio_native_test.dart` 测试暂停、seek、交叉淡化和非 1× 速度。
3. 接入 Android 与普通 iOS 文件播放，测试耳机、蓝牙、后台、低性能设备和采样率切换。确认后再将默认播放器音效切到 Rust 内核。
4. 保持同仓库独立包，直到确有第二个消费项目或需要独立发版；到那时沿用相同 C 接口和兼容性测试拆出仓库。

```powershell
cargo test --manifest-path packages/bloomee_dsp/Cargo.toml --target-dir build/bloomee-dsp
cargo build --manifest-path packages/bloomee_dsp/Cargo.toml --target-dir build/bloomee-dsp --release
```
