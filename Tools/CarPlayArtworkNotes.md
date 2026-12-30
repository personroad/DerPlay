# Build025 CarPlayArtwork experimental protocol intake

基线 cb77349（BalancedCard）。只采用 CarPlay 的 iAP2 原生数据通道；不读取其他 App 的私有全局媒体接口、不分析视频、不查询网络封面。默认关闭实验开关（设置→主页背景→CarPlay 封面取色（实验））；停止后打开并重新启动本机 CarPlay。远程 iPad 源、开关关闭的现有会话不扩展识别能力。实验模式修改 SYN 和 identification，因此真实 iPhone 仍可能拒绝；关闭开关重连恢复原行为，未实现自动重试降级。

协议依据（第三方公开接收端/观测，不是 DerPlay 真机证据）：
- https://github.com/shilapi/xcertplay/blob/master/shared/src/main/java/com/shilapi/xcertplay/iap2/message/Iap2Messages.kt — 0x5000 空参数请求组、0x5001 增量组、0x5002 停止、播放状态。
- https://github.com/shilapi/xcertplay/blob/master/shared/src/main/java/com/shilapi/xcertplay/iap2/session/Iap2FileTransferReceiver.kt — Setup/Start、首/中/末片、成功/失败、type 2、单片和长度检查。独立实现，并未复制其源码。
- https://github.com/mossyhub/openautolink/blob/main/docs/carplay-cluster-metadata-handoff.md — 独立文件会话与封面引用关联、字段布局、边界。
- https://dashboard-docs.redline-labs.com/design/carplay-port.html — 其他接收器硬件结果，不代表本机端点兼容。

本实现仅接受本次主动声明、对端确认的独立 v2 文件会话（ID 12）；认证、识别及本机控制验证完成后才订阅。只接收当前已引用的 type 2 文件，2 MiB 上限，单个在途文件，30 秒超时，原始尺寸不超过4096×4096，缩略图512px。拒绝提前到达的未引用文件，避免错误关联；如真实设备先发文件再发引用，需要在真机证据基础上调整。仅内存保留当前封面与必要元数据；诊断仅计数、状态和长度异常类别，未写入曲名、原图或账号信息。既有链路的 ACK/重传能力不在本轮重写范围内；真实分片顺序、重传、ID复用和所有互联模式兼容性仍待验证。

相同编码字节不重复解码，归一化512px缩略图PNG相同不重复取色；背景使用现有分区取色、SwiftUI 0.8s opacity 过渡，减弱动态效果时立即更新。暂停保留；停止并清空会话或断开清除；零长度、非法图或超时回退到自定义图片/默认渐变。新封面传输中短暂保留上一张，避免闪烁。同一专辑的增量标题更新允许继续使用其封面。保留自定义预览布局，裁切改为全图可拖动选框、双指缩放，直接按源像素裁切。编码不同但归一化缩略图PNG相同也不重算；不同压缩导致像素变化时仍可能重算。真实跨渐变视觉效果待验。

测试：Tools/CarPlayArtworkSmoke.swift 编译实际 Foundation 协议处理器并运行合成分片；已接入 test_derplay_transplants.sh。旧 MPNowPlayingInfoCenter 的 UI 门禁已改为验证仅 iAP2 来源；保留其他布局检查。

真机验证：先用本机 CarPlay 模式，打开实验开关再启动；设置→主页背景→查看封面接收诊断，检查 negotiated/subscribed/updates/completed/rejected，另看“封面来源”。依次播放不同封面、同一专辑换歌、暂停/恢复、清除音乐会话、断开、无封面；之后分别验证浏览器/CarLife/亿连/CarLink。若连接失败关闭实验开关再启动，保存日志。当前没有真实 iPhone 或 Apple SDK，未确认 iAP2 会话协商成功或正式 Xcode 编译。
