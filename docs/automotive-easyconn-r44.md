# Clean-R44 汽车亿连会话及 TCP 验证

基线 R43，保持 CarWithin 唯一主业务上游，汽车 Adapter 独立，保留原有 68 档（64 上游 + 4 实验档），不改产品版本，不自动跨协议选择或降低认证。本轮只修改三个 App Swift 文件，设置页与车型源码完全不变。

## 实际改动
- Ford 普通明文会话独立媒体/视频通道归属；隔离重复回连；明确普通媒体命令、开流、拉帧顺序。配置/开流/版本/心跳只允许媒体通道，视频通道只允许已协商后的空载荷拉帧。错误终止会话，原有有限恢复流程保留。活动媒体链路关闭后释放会话；上游其他车型不改变。
- Ford 逐个回应拉帧（待处理上限64），CfmotoOutput 在无源画面或编码节奏未到时返回合法零长度帧，避免等首帧而无回复；真实编码性能待 Apple 验证。汽车普通视频仅接受 H.264 或原有0缺省声明（Ford 要求2）；不改变其他 PXC 编码字段处理。
- Ford 0x40010 触控事件采用参考源码低字节 phase 定义，Headlink 仍使用全字段；不同通道/方言不混用。原始黑边、单指、默认关闭及断线释放保留。
- Ford 0x10350：仅解析 Int32 code/type（拒绝布尔、分数、越界、缺项），日志不含原始 JSON，按参考回复 0x10351 或参数错误 0x80000020。未执行方向盘控制、音量或 HID 键。参考 DashCast.Ford App/EasyConnWire.swift touchEvent/observeBusiness 与 EasyConnSender.swift handle（GPL-3.0-or-later，R43 NOTICE）；未移植认证资料。

## 实际测试与限制
- `python3 Tools/test_derplay_automotive_tcp.py`：8 次实际 loopback TCP 会话（Ford 正常及再连接、Headlink、重复连接、改变尺寸、提前拉帧、错误编码、认证挑战）；真实 PxcConnection/TailingProtocol，Linux 临时 Glibc socket 适配；签名/发现依赖 stub 明确拒绝或未启用，无真实认证或 mDNS。测试视频为合成 Annex B 字节，只验网络帧边界；触控只验回调非真实 HID。无 Apple 视频硬件、无真实车机。macOS 路径使用原 TailingSocket，尚未在 macOS 运行，作为手动专项工具，不伪称 CI 已验收。
- 原纯逻辑353/272/101检查保留，新增12检查（汽车编码防护及按键字段），上游64档、R41 67档及各旧 profile 签名检查通过。原版/设置/身份/Legacy/Swift parse 通过。
- 原上游审计严格逐文件对照因既有4个扩展仍返回1；原始报警保留。本轮新增 `--extension-baseline`，只在批准的既有设置与车型文件逐字节相等且上游菜单前缀不变时允许既有扩展差异；仍要求208个上游行无缺口、8根路由及可编辑控件。使用从精确R43提交提取的两文件验证通过；篡改基线的负向测试返回1（预期）。此模式不能替代新版差异人工审计。
- 全量 Core/BMS、Apple 编译、Windows、汽车/摩托真机、USB、自动配网、音频、真实方向盘映射、跨协议自动识别仍未验收或未接入。T01–T07 与 EC01–EC15 无销项。
