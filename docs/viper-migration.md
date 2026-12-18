# RootlessViPER4Android 迁移范围

参考本地 `D:\MyLearn\RootlessViPER4Android` 的提交 `74afb33150c83334738a9efdc32681735c7a549f`。以 `README.md`、`app/src/main/res/xml/dsp_*_preferences.xml` 和 `libjamesdsp` 的 `jdspController.c`、`Effects/` 为准。以下是 Bloomee 本地文件播放器的能力，不包含系统捕获、其他应用、Android HAL 或全局音量钩子。

| 项目 | 现状 |
| --- | --- |
| **输出限幅** | 新增峰值、tanh 软削波、关闭和 ViPER Classic 四档；可调输出前置于限幅的增益、峰值上限和释放。Classic 保留 256 帧窗口及 255 帧前瞻延迟（48 kHz 约 5.3 ms）。精细音量在限幅后独立衰减，与系统或播放器主音量分开。 |
| **动态与响度** | 新增 AGC、FET、三频段瞬态塑形、动态 EQ、Maximizer、滚动 LUFS 和经典等响补偿。Maximizer 可估算采样间峰值，不是合规 True Peak 测量；LUFS 使用有限历史窗口，不扫描整首歌；等响补偿使用手动监听电平。 |
| **空间与路由** | 原有宽度、BS2B、Cure+、Headphone Surround+、Field Surround、Differential Surround 和混响保留。新增多频段声像、声道平衡/单声道/交换和回声。回声支持单声道、立体声和乒乓模式，以及反馈滤波、调制、扩散、降采样/位深和削波。 |
| **低音与音色** | 原有 ViPER Bass、动态低音、Clarity、Spectrum Extension、扬声器优化、真空管和独立 AnalogX 模拟保留。新增低频整形、双频带低音激励器、九路次谐波（`f/2` 至 `f/10`）、谐波激励、磁带/黑胶及紧凑版多频段失真。 |
| **校正** | 新增可编辑、逐声道的 IIR 参数 EQ，最多 32 段；可导入上游 `PEQ:` 格式及 Equalizer APO/AutoEQ 的参数滤波文本子集。新增 ViPER-DDC `.vdc` 导入，44.1/48 kHz 使用各自的滤波系数（传参精度 1e-8），其他速率双线性重映射。没有打包或下载上游 DDC 曲线库。 |
| **频谱塑形** | 新增可调频率范围、焦点、灵敏度与响应速度的 STFT 频谱削峰，可选中置/侧向、持续音保护和差分试听。48 kHz 时有 1023 帧处理延迟；关闭时不引入该延迟。 |

## 尚未迁移

- **IR 卷积、HRTF 串馈预设、Binaural Upmix 和 SOFA/HRIR。** 现有耳机环绕或混响不是这些功能的替代。需要可分发数据或受验证的用户导入，以及跨采样率、长尾和延迟测试。
- **FIR 固定频段/任意曲线 Graphic EQ、线性相位 PEQ、自动 Match EQ。** 可导入参数 EQ 预设，但没有移植上游的曲线匹配求解、图形画布、目标曲线库或在线预设目录。现有十段 EQ 保留。
- **独立变调、EEL2/Liveprog、STFT/小波多频段 Compander 模式。** 现有保音高变速和时域压缩不等同于这些功能。
- **自定义处理顺序、全套预设/卡片布局、ISO 226 模式和音量自动跟随。** 当前保留旧音效的相对顺序，限制器始终在链尾、精细音量在其后。
- **实时语音降噪/人声隔离。** Bloomee 另有离线人声/伴奏分离，不是上游的实时降噪模式。

这里的「迁移」指同用途的 Rust 处理和可调整参数，不表示两边每个模型或预设的 PCM 逐样本相同。播放器使用匹配的自有 libmpv；iOS 的受保护系统音乐仍由 AVPlayer 播放，不经过此链。限幅器控制数字样本峰值，不是耳机声压校准。
