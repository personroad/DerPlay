# F04 第二轮开发检查点
基线 Build144 7655ffef，累积上一轮补丁。非正式候选。

- A01/A02/F01：静态审查。CarPlayAudio 在 renderQueue 解密、解码并播放或交给浏览器；BackgroundKeepAlive 与 CarPlayPictureInPicture 在宿主操作共享 AVAudioSession；ProjectionAudioSession 在 renderQueue 释放。尚未统一所有操作。
- B01/B05/B06/I01：音频开关判定为 required || (userEnabled && (originalSupported || upstreamSupported))，新增16组合测试。NS125LA、RT150E、UFR150 VVL、easyConnLegacy 强制兼容保留。CarPlayInfo 声明和 CarPlayMediaSession 接收均受 audioEnabled 控制；真实协商待设备。
- F03：后台保活收到中断开始通知后，阻止 watchdog、路由变化、媒体重置触发重新激活，直到中断结束。保留原有中断结束恢复策略（不检查 shouldResume），待真机验证；媒体服务重置与缺失结束通知场景待验证。
- F04：保活启动失败时清除持有标志及播放器，并请求共享 owner 按空闲条件释放。PiP 与其他会话的交错仍需设备验证。
- D02/D04/D05/D06/H01-H05：静态审查 ReceiverAudioFormat 支持 PCM 8–48 kHz、单/双声道、16位；AAC-LC 44.1/48 kHz 双声道，Opus 16/24/48 kHz 单声道。NativeAudioDecoder 输出 Float32 PCM，保留协商采样率与声道数；实际系统混音及浏览器后续编码不在此结论内。未证明无损、Atmos 或空间音频。未改协议。
- I03/I04：Core 75/75，来源回归13/13，架构所有权及宿主语法检查通过。Apple 编译、设备运行、ABI 二进制验收未执行。
- 所有54项仍按 F04-CHECKPOINT.md 跟踪，本文件为增量状态；不宣称完成任何设备验收。
