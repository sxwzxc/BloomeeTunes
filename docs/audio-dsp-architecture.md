# Bloomee DSP：自有音效内核

## 目的与现状

Bloomee 要处理自己播放的采样，不接管设备上的其他应用，也不调用系统均衡器、Dolby 或 Android `AudioEffect`。系统只提供设备输出和必要的媒体访问；可听见的音效由应用分发的代码生成。

参考项目的可迁移范围见 [RootlessJamesDSP 上游调研](audio-dsp-upstream-research.md)。

- `packages/bloomee_dsp` 是独立 Cargo 包，包含 JamesDSP Progenitor 2 混响、动态低音和时域压缩，以及原有立体声扩展与耳机空间。混响的 C 算法随 Rust 包一起编译；全程不依赖 Flutter、解码器、文件或系统音效 API。耳机空间是双声道模拟，不是多声道或 HRTF。
- 包可独立产出动态库和静态库。`include/bloomee_dsp.h` 定义 C 接口，不依赖播放器代码。
- C ABI 2 追加预设 ID、动态低音最大增益以及压缩强度和响应时间。Android 和 iOS 正式工作流校验成品中含 ABI 2；[Windows 构建](../packages/bloomee_mpv/README.md)通过 `BLOOMEE_MPV_RUNTIME_DIR` 使用同一套 DSP。旧运行库仍可播放、变速和使用原均衡器，但不会收到新音效参数。

### JamesDSP 单项移植

混响保留原版早期反射、调制延迟网络和预设湿声。Bloomee 从混响网络只取湿声，再与原本的直达声相加；不因选择预设固定降低干声。自定义模式继续提供混响比例与房间大小。动态低音用降采样频谱选择增强中心和增益，启用时需要约 4 ms 前瞻。时域压缩使用 JamesDSP 的 16 频段 Gammatone 检测与双声道联动增益，界面提供统一的压缩强度与响应时间，不移植 STFT、小波或七点曲线编辑器。三项效果启用时使用原思路的双声道限峰保护。出处与改动见[第三方说明](../packages/bloomee_dsp/THIRD_PARTY.md)。

## 模块分工

| 模块 | 负责 | 不负责 |
| --- | --- | --- |
| `bloomee_dsp` | 接收交错立体声 PCM；处理混响、低音、压缩和环绕；维护每条通道的独立状态 | 解码、音频设备、Flutter、文件访问、队列与播放时钟 |
| 播放适配 | 取得 PCM；必要时转换声道；在每条播放通道持有一个 DSP 实例；控制改参、切歌、跳转、销毁 | 算法和参数实现 |
| 应用 | 展示预设、保存用户选择与当前速度、媒体会话、交叉淡化、歌词和触感同步 | 操作 PCM 缓冲或调用平台系统音效 |

接入顺序：`解码 → 保音高变速 → 每条播放通道 DSP → 原有音量/交叉淡化 → 设备输出`。跳转或切歌时清理该通道的延迟线，不丢用户设置；交叉淡化期间两条通道各有独立状态，不能共享混响尾音。试听时也必须使用相同内核，否则预设听起来会与实际播放不同。

变速先保留引擎现成实现，它改变音频样本数量并影响时钟，不与等长的 `process` 接口混在一起。将来要让变速也由自有模块管理，另设有输入/输出计数和延迟报告的流式变速接口；先验证定位、歌词、触感同步后再替换。

## 推荐接入路径

**保留 mpv 的传输和设备输出，独立构建一个带薄接入层的 libmpv。** 在原生音频滤镜阶段把 PCM 交给 `bloomee_dsp`，每条音频通道创建一个实例。播放器侧只传参数和生命周期事件。应用打包时消费匹配架构的运行库，不在运行时自行下载。启用混响或环绕会把输入转换为双声道；两个效果关闭时不插入 Rust 滤镜，不改变原声的声道布局。

[libmpv 的公开 `stream_cb` 接口](https://github.com/mpv-player/mpv/blob/master/include/mpv/stream_cb.h) 提供的是媒体读取/寻址，不是解码后的实时 PCM 回调。因此使用固定版本的 mpv 原生音频滤镜，保留解码、输出、预载和后台播放由现有实现负责。运行中调整效果会重新配置滤镜链；暂不承诺参数切换完全无缝。

iOS `system` 媒体引用有单独的 AVPlayer 路径。没有拿到可供本应用处理的 PCM 时，保持现有播放和可用的倍速，明确禁用混响与环绕。普通文件的原生播放路径可以随 Rust 接入层获得音效；系统音乐库仍需另行验证，不承诺绕过受保护内容的访问限制。

## 验证顺序

1. 独立构建内核，先用固定 PCM 测精确旁通、混响尾音、立体声响应、独立实例和清空状态；再做基于实际音乐的试听与峰值/延迟对比。
2. Windows 上用 `test_windows_pcm.py` 比对播放输出与独立内核的结果，再用 `playback_audio_native_test.dart` 测试暂停、seek、交叉淡化和非 1× 速度。
3. 接入 Android 与普通 iOS 文件播放，测试耳机、蓝牙、后台、低性能设备和采样率切换。确认后再将默认播放器音效切到 Rust 内核。
4. 保持同仓库独立包，直到确有第二个消费项目或需要独立发版；到那时沿用相同 C 接口和兼容性测试拆出仓库。

```powershell
cargo test --manifest-path packages/bloomee_dsp/Cargo.toml --target-dir build/bloomee-dsp
cargo build --manifest-path packages/bloomee_dsp/Cargo.toml --target-dir build/bloomee-dsp --release
```
