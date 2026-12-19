# F04 音频数据路径审计（Build144 Fix1 / Latest-F04）

## 结论先行

当前代码不是“iPhone 将 CarPlay 音频原封不动直传到另一台车机”的透明桥接器。`CarPlayAudio` 位于 CarPlay 接收端：它接收 iPhone 发来的 RTP 音频数据报，验证并解密载荷，再由 `NativeAudioDecoder` 将 AAC/Opus 解码为 Float32 PCM，最后交给本机 `AVAudioEngine` / `AVAudioPlayerNode` 播放。若启用浏览器音频输出，同一解码后的 PCM buffer 会被送到浏览器 WebSocket 输出适配层，并量化为 PCM16。

因此，协议 RTP 载荷不是当前系统音频播放设备的直接输入；系统输出链路必须获得设备可播放的 PCM/AudioUnit 格式。不能把当前实现称为压缩载荷零转码直通，也不能声称已实现 Apple Music 无损或 Atmos 透传。

## 当前接收及播放路径

```text
iPhone / CarPlay sender
  -> encrypted RTP datagram
  -> AudioDatagramPort
  -> AudioStream.receive()
       RTP header / replay-window validation
       ChaChaPoly authentication + decryption
  -> CarPlayAudio.receive()
  -> NativeAudioDecoder.decode()
       AAC-LC / Opus: AVAudioConverter -> Float32 PCM
       PCM16: endian/sample conversion -> Float32 PCM
  -> AVAudioPlayerNode.scheduleBuffer()
  -> AVAudioEngine output graph
  -> iOS AVAudioSession selected output route
```

## 可选浏览器分支

当 `ProjectionAudioPolicy.route(...)` 判定允许浏览器播放时，`CarPlayMediaSession` 设置 `CarPlayAudio.onBrowserAudio`。`CarPlayAudio.receive()` 在解码后将同一 `AVAudioPCMBuffer` 交给回调，并不再走本地 `AVAudioPlayerNode` 分支。`NativeReceiver` 使用 `AudioRouter` 将该 buffer 交给 `VideoOutputServer.appendAudio()`；该适配层将 Float32 样本量化为 PCM16 little-endian，再通过 WebSocket 发送。

```text
RTP -> authenticate/decrypt -> decode to Float32 PCM
  -> AudioRouter (same buffer reference; no Core copy/conversion)
  -> VideoOutputServer (Float32 -> PCM16 quantization)
  -> WebSocket browser receiver
```

## 哪些步骤是必要的，哪些是额外成本

| 阶段 | 当前行为 | 判断 |
|---|---|---|
| RTP 解析、认证、解密 | 必须执行 | 协议/安全要求；不改变音频采样值 |
| AAC/Opus 解码 | 当前本机播放必须执行 | 输出设备图接收 PCM；这是解码，不是额外重复编码 |
| PCM16 -> Float32 | 当前 PCM 播放图需要 | 数值格式转换；正确归一化不会额外做有损编解码 |
| AVAudioEngine 输出 | 当前本机播放路径 | 系统输出图；可能受系统路由/硬件格式影响 |
| Core AudioRouter | 传递同一个 buffer 引用 | 不复制、不混音、不重采样 |
| 浏览器 Float32 -> PCM16 | 仅浏览器输出 | 额外量化，浏览器线路有效位深受 PCM16 限制 |
| AAC/Opus 再编码 | 当前上述发送路径未发现 | 不应凭空增加；需继续审计具体输出目标 |

## 关键架构边界

1. `CarWithin` 当前承担 CarPlay 接收端协议及音频播放，不是透明压缩音频桥。
2. `AudioRouter` 位于 DerPlayCore，仅分发已解码 buffer；不应增加转换、混音、重采样或复制。
3. `VideoOutputServer` 是浏览器专用适配器，不能成为本机原生播放的必经层。
4. SDK Epoch 1 公开契约保持冻结；本轮不修改公开接口。
5. CarWithin 上游来源锁和同步门禁保持原样；未经上游兼容审查，不在引擎内部引入新的转码旁路。

## 尚未证明的事项

- AVAudioEngine / iOS 实际输出硬件格式、系统重采样和路由切换行为需要 Apple 平台及真机测量。
- iPhone 端协商得到的 AAC/Opus 码流是否可被其他目标原样转发，取决于目标接收端协议及其是否接受相同 codec/configuration/时钟；当前车机输出并没有已验证的压缩码流 sink。
- Apple Music 无损、Hi-Res、Dolby Atmos、AirPods 空间音频均不能从当前 PCM 播放路径推断为已支持。
- 本文件是基于当前源码的路径审计，不代表端到端设备测量或产品验收。

## Build145 音质取证

上文为接管基线。当前 Provider 的浏览器 PCM16 分支将网络大端样本读入本机交错 Int16，并沿用浏览器 PCM16 小端线路。连续播放的中英文生产脚本已通过全部 Int16 值、六种采样率及单/双声道的 Node 对照。原生播放继续使用 AVAudioEngine，开启播放时记录协商格式、Mixer 格式和当时的 iOS 会话采样率及声道。Apple 平台的实际设备输出以端侧测量为准。Apple 提供 `AVAudioSession.sampleRate` 读取当前值。［[Apple AVAudioSession](https://developer.apple.com/documentation/avfaudio/avaudiosession/setpreferredsamplerate%28_%3A%29)］

用同一台 iPhone、同一素材、同一输出和同一音量对照 Build144、Build145 音频开启、Build145 音频关闭、原生 CarPlay。对公开测试信号记录素材格式、协商格式、Mixer、系统会话及可读的数字接收端格式，分别核对声道与频率。只有真实数字输出可观测时才比较样本。Apple Music 的无损标记是素材和系统设置观察项，蓝牙链路按具体连接能力记录。［[Apple Music 无损说明](https://support.apple.com/en-us/118295)］

对支持 Dolby Atmos 的选定曲目同时记录音乐设置、接收端模式和 AirPods 控制中心空间音频状态。验证连接、切换、退出投屏和中断后的状态。现有 CarPlay 接收能力仍为单/双声道 PCM16、AAC-LC 及单声道 Opus，因此 H01–H05 的实际无损、空间音频和高规格通过条件需要对应路由的设备证据。［[Apple Music 空间音频说明](https://support.apple.com/en-ie/109354)］

### CarAudio route policy (Increment19 review)

The current provider still contains a blanket `portType == .carAudio` guard. It suppresses native playback before `prepareProjectionPlayback()` can activate the shared session. This can explain why a route appears in Control Center but returns to the previous output, and it prevents native audio from reaching any system-selected `.carAudio` output. Increment19 investigated removing this guard, but reverted that provider-source edit because the active CarWithin source lock only permits reviewed provider revisions; no approved provider revision or Apple/device evidence was available. Therefore the guard remains an unresolved P0 issue.

The existing SETUP-time data-path decision is mutually exclusive: a permitted browser route receives the decoded buffer through `onBrowserAudio` and returns without scheduling the native player; otherwise the native AVAudioEngine path is selected. Private playback/capture remains local and is never forwarded to browser viewers. This provides application-level separation, but it does not prove the iOS `.carAudio` route cannot create a device-level loop. A reviewed provider change plus real iPhone/CarPlay tests is required before changing the guard. No physical/virtual `.carAudio` classification, speaker override, or route forcing is an acceptable substitute.

### Increment16
Route diagnostics no longer record port names or persistent UIDs; the earlier diagnostic description above is historical. Browser PCM admission bounds pending work to 32 packets and expires packets after 250 ms of host queue age. This is a conservative latency/memory limit, not measured device tuning.

### Increment20 local provider review (supersedes Increment19 route guard)
The blanket `.carAudio` guard has been removed in local-integrated checkpoint20. The native graph follows the selected route; the browser branch still returns before local playback. Local-only projection remains audio-disabled. CarLife and automotive EasyConn now wait for real protocol readiness before freezing the source audio declaration; browser native output waits for video-ready handshake without enabling browser PCM. These are application-level data-path controls, not proof of absence of iOS loopback. The provider review and device gate explicitly require low-volume physical route/feedback testing. No codec/bit-depth/ABI expansion.
