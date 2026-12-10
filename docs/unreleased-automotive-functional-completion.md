# Build47 未发布功能开发工作区（第二次集中工作提交）

继承上一未发布工作提交 `0fccffbe426a96476ad566c96a3466e2afde720f`，保留其中 R518 自由区域、扫码入网与发送记录功能。不是 Build48，不生成 IPA、发布标签、更新清单或部署包。唯一活动任务台账位于交付工作区 `AI-Handoff/16-ACTIVE-SCOPE.md`，此前文档为历史证据。

## 实际功能增量

- EC06/EC07：汽车媒体配置可在同一 TCP 会话内调整 FPS 与码率；尺寸变化仍重新连接。配置应答与视频发送串行化，媒体版本变化使旧版本帧无效，第一帧必须为关键帧，释放触控并阻止旧按键。复用原编码器重新配置。拥塞策略观察完整两秒 TCP 写入时间窗口，连续拥塞减码率，连续正常窗口逐步恢复，不超过车机与本地目标；不是车机显示延迟或实际链路带宽测量。
- EC08：画面设置中新增可选 H.264 直传（默认兼容转码）。复用原 ZeehoRelayBuffer、AnnexB、VideoParameterSets、当前 PXC 发送链；要求实际 CarPlay 计划尺寸/FPS 与车机输出一致，CoreMedia SPS 尺寸验证与 Baseline profile 检查、完整 SPS/PPS/IDR、GOP 有界队列。源不兼容、重复 GOP 积压、关键帧超时、连续实测超码率或拥塞时回到兼容转码，不丢弃单独的依赖帧来伪装降帧率。动态重协商后使用转码。此功能不修改原极核直传或摩托车默认参数。
- EC09/EC10：Ford 仍使用业务 0x40010 单指；Headlink 使用媒体 0x0020，独立槽 0/1，按下/移动/抬起、黑边拒绝、断线释放、媒体版本释放。可选 Headlink HOME/BACK（type 4，1042/1044）；MENU 无既有匹配不执行。Ford 增加已有 HID MediaKey.play/pause 的独立映射（4160/4163），不将其误映射为切换播放；原八类单击保持。音量、导航、四向、双击/长按仍只诊断：参考工程未执行，现有 CarPlay 控制无已证实对应行为。控制开关默认关闭。
- EC13/EC12：发送记录页可显式绑定当前 SSID+BSSID，显示绑定数量、解除绑定、删除记录同时清除关联。相同私有 IP/SSID 的两台车不会自动混用；匹配可手动确认恢复。独立可选“车机 Wi-Fi 自动启动（实验）”仅在前台、停止状态、已明确绑定当前网络、同子网、已配置 Wi-Fi 参数及证书等条件成立时恢复已授权配置并使用原启动生命周期；手工停止后抑制同网络自动再次启动。无权限、未知网络、未知记录不会启动。BSSID 是本地网络提示，不是已认证车辆身份；无自动降级认证或未经授权的 Ford 尝试。不承诺唤醒睡眠车机、后台自动拉起 iOS 或自动加入任意网络。需要有效 Wi-Fi 信息签名授权及 iOS 实机验证。原显式系统入网流程保留。

## 证据和限制

- `Tools/test_derplay_automotive_tcp.py` 使用真实本地 TCP 和生产 PxcConnection；新增同一会话 4032×756 60FPS/8Mbps→30FPS/4Mbps 协商，旧版本及非关键首帧拒绝；Headlink 两指独立报文和 HOME/BACK，以及 Ford 播放/暂停回调均验证。Linux socket 临时适配、测试视频报文非真实 iPhone 画面，不代表实车或 HID 验收。
- `Tools/test_derplay_automotive_media.py` 用 FFmpeg 生成真实 Baseline 样本，经生产直传逻辑和原 FIFO 转发，比较编码 slice 及全部15帧解码像素 hash；不兼容配置、IDR等待、码率回退、拥塞策略和槽位状态有测试。Linux 注入已知样本尺寸替代 CoreMedia，不等同 Apple 编解码器完整测试。
- `Tools/DerPlayAutomotiveProfilesSmoke.swift` 验证精确网络绑定、相同 SSID/不同 BSSID、不同记录协议、重复保存与解除/删除。不是 iOS 系统网络读取或车机启动实测。
- 原版移植、设置融合、身份/Legacy、现有 68 个档位与旧车型签名、App/Widget Build47 版本、全部 App Swift parse 通过。上游静态设置字面 208 项零缺口，8 条根路由保留；严格整文件检查仍提示已授权的 64/68 档与扩展方法差异，保留原报警，不声称动态菜单无遗漏。
- T06：本地无 `ffc00a1409a1` 对象，只读 `git ls-remote https://github.com/xmz28/CarWithin.git HEAD` 实际失败，无法解析 github.com（exit 128）；不合并或伪造历史。
- 参考：用户上传 DashCast.Ford `App/EasyConnWire.swift`、Headlink `docs/protocol/input.md`、`docs/protocol/pxc.md`、`docs/protocol/audio.md`（明确 no data）、`docs/protocol/transport-usb.md`（Android AOA/ADB）；AA-Bridge/CarAALink 是 Android 实现，不能证明 iOS USB 可用。OpenCfMoto-iOS 保留原参考路径。新增实现复用项目自身原 FIFO、HID、设置和网络生命周期；既有 LICENSE 和第三方署名保留。原生音频/麦克风、未知汽车自动协议识别、主动唤醒和完整自动配网尚未获得必要协议证据；iOS External Accessory 需要相应 MFi 附件及声明协议，不能拿 Android AOA/ADB 当 iOS 可用实现。
- Apple SDK、实际签名配置、Windows、真实车辆和浏览器验收仍不可用。全量 Core/BMS 本轮未重跑；此前 CommonCrypto 缺失阻塞保留。不声称已完成全部任务，不增加 Build。
