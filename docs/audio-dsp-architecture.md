# Bloomee DSP：自有音效内核

## 目的与现状

Bloomee 要处理自己播放的采样，不接管设备上的其他应用，也不调用系统均衡器、Dolby 或 Android `AudioEffect`。系统只提供设备输出和必要的媒体访问；可听见的音效由应用分发的代码生成。

参考项目的可迁移范围见 [RootlessJamesDSP 上游调研](audio-dsp-upstream-research.md)。

- `packages/bloomee_dsp` 是独立 Cargo 包，包含 JamesDSP Progenitor 2 混响、动态低音、时域压缩、声场宽度和 BS2B 交叉反馈，以及 Bloomee 的侧声扩散和 ViPER 音效组。原有混响的 C 算法随 Rust 包一起编译；全程不依赖 Flutter、解码器、文件或系统音效 API。
- 包可独立产出动态库和静态库。`include/bloomee_dsp.h` 定义 C 接口，不依赖播放器代码。
- C ABI 4 增加 ViPER 音效组，保留 ABI 1–3 的设置入口。Android 和 iOS 正式工作流校验成品包含 `-bloomee-dsp4` 运行库；[Windows 构建](../packages/bloomee_mpv/README.md)通过 `BLOOMEE_MPV_RUNTIME_DIR` 使用同一套 DSP。旧运行库仍可播放、变速和使用原均衡器，但不会收到新音效参数。

### JamesDSP 单项移植

混响保留原版早期反射、调制延迟网络和预设湿声。Bloomee 从混响网络只取湿声，再与原本的直达声相加；不因选择预设固定降低干声。自定义模式继续提供混响比例与房间大小。动态低音用降采样频谱选择增强中心和增益，启用时需要约 4 ms 前瞻。时域压缩使用 JamesDSP 的 16 频段 Gammatone 检测与双声道联动增益，界面提供统一的压缩强度与响应时间，不移植 STFT、小波或七点曲线编辑器。

声场宽度使用原版五频段滤波器组，范围 30–75，50 时直接旁通。交叉反馈移植原版 BS2B 弱、强两档，不包含依赖 HRTF 脉冲响应的四种空间预设。侧声扩散是原先的「差分环绕」，对左右差分做带限和 12 ms 延迟，再以相反极性混回两声道；居中的单声道没有扩散分量。三项空间效果按「交叉反馈 → 宽度 → 侧声扩散」依次处理，再进入混响。

### ViPER 音效组

从 RootlessViPER4Android 的算法与参数设计移植到同一个 PCM 内核。真正的差分环绕对左右声道各自施加 0–50 ms 延时（默认 0 / 10 ms），与保留的侧声扩散独立；它是面向耳机的立体声效果，不生成离散多声道。ViPER 混响同 JamesDSP 混响分开，包含经典、板式、音乐厅、房间及两种柔和模型。ViPER 动态低音保留 19 个预设和手动参数。Cure+ 是耳机串馈，不提供校准的声压或听力保护。AnalogX 音色为独立模拟。

ViPER 音效组在旧有音效之后、双声道联动限峰之前处理，各开关在保存设置中相互独立。实现出处与差异见[第三方说明](../packages/bloomee_dsp/THIRD_PARTY.md)，传参格式见[DSP 文档](../packages/bloomee_dsp/README.md)。

## 模块分工

| 模块 | 负责 | 不负责 |
| --- | --- | --- |
| `bloomee_dsp` | 接收交错立体声 PCM；处理混响、低音、压缩和空间效果；维护每条通道的独立状态 | 解码、音频设备、Flutter、文件访问、队列与播放时钟 |
| 播放适配 | 取得 PCM；必要时转换声道；在每条播放通道持有一个 DSP 实例；控制改参、切歌、跳转、销毁 | 算法和参数实现 |
| 应用 | 展示预设、保存用户选择与当前速度、媒体会话、交叉淡化、歌词和触感同步 | 操作 PCM 缓冲或调用平台系统音效 |

接入顺序：`解码 → 保音高变速 → 每条播放通道 DSP → 原有音量/交叉淡化 → 设备输出`。跳转或切歌时清理该通道的延迟线，不丢用户设置；交叉淡化期间两条通道各有独立状态，不能共享混响尾音。试听时也必须使用相同内核，否则预设听起来会与实际播放不同。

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
