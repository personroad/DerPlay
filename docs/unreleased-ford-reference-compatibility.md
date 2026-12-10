# Build47 未发布：用户实测参考项目的汽车亿连兼容

用户确认上传的开源亿连参考项目可实测使用，要求按参考实现处理，不再将重新抓包作为已知无线通道开发的前置条件。采用 DashCast.Ford iOS 无线流程，Headlink 文档/源码作为补充，保持 CarWithin 为唯一主业务上游。参考源码的实际使用不等于 DerPlay 已实车通过。

## 实现
- Ford `App/InstrumentDiscovery.swift` / `App/ReceiverConfiguration.swift` / `App/InstrumentWiFiWaiter.swift`：在明确选择 Ford 普通连接时允许普通 EasyConn Bonjour 服务（无 packagename 也可），实际 Wi-Fi 网关候选；手动个人热点的活动 bridge IPv4 路径（不用猜 IP）。Headlink `docs/protocol/transport-wifi.md` / `CarDiscovery.kt` 的 EC_MIRROR 服务名称也允许作为候选，**不据此判断协议版本或自动降级认证**。保留手动 IP。当前只尝试首个发现的合格候选；不等同参考项目完整多候选流程。
- Ford `App/EasyConnWire.swift` EasyConnInvitation：汽车扫码/粘贴离线解析官方域名/自定义 scheme 及受限私网 `/connect`、SSID、密码、可选 IP/信道；禁止重复字段及不合法地址，不访问二维码网址，Ford 无 IP 时清除旧车地址；系统授权加入及手动加入均保留。
- Ford 参考配置：确认后选普通连接、30 FPS、H.264 兼容转码、Ford 单指触控；复用原有实际网络及地址。保存已协商发送尺寸，自动画布默认 2016×756；上游 CarPlay 源最大单边 3840、汽车目标单边 4096、像素预算 4K、码率上限 10 Mbps 仍保留。无线音频使用手机/车机蓝牙，未新增原生车机音频。
- 独立车机测试图案：复用 CfmotoOutput 的真实测试图渲染和编码、PXC 连接及释放；无需启动 CarPlay 或 MFi；标记发送记录为测试，按实际关键帧写入保存协商尺寸。车机确认出画后停止图案，再启动原有 CarPlay（重新建立连接，非无缝切换）。保持测试状态编辑锁及前台自动启动隔离。
- Ford 辅助业务：普通请求按参考回复 unsupported，BLE HID 状态合法通知应答，非法字段/扩展头返回参数错误；不执行未知扩展/按键，不虚构状态。单向消息、响应不回包。仍明确拒绝认证挑战，保留实际 DerPlay 包名而非 Ford 参考包名。
- 原上游功能、设置、车型与签名权限保持。参考项目未提供可直接移植的 iOS 有线 AOA/ADB、原生音频/麦克风、未知协议自动认证或主动唤醒，均非上述已知无线流程的先决条件；这些超出参考无线流程的扩展仍保留原任务未验收/未完成状态，不擅自取消。

## 本轮实际验证
`Test-Logs/ford-reference/`：独立 Foundation 解析/配置/存储实际编译通过；实际本地 TCP 的辅助请求、不支持应答和非法拒绝场景通过，已有会话回归通过；设置融合、原版移植、所有 App Swift 语法解析通过。上游审计 208 字面声明零缺口，严格整文件比较返回差异（已有扩展 + 本次设置/QR 接线），不隐藏报警。Linux 未运行 UIKit、Bonjour/iOS gateway/bridge、系统扫码入网、VideoToolbox 或真实车机；Apple 完整编译、签名及车辆出画待验证。未重新运行全量 Core/BMS。
