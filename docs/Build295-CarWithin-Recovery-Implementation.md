# Build295 — UPSTREAM-05/06 恢复专项实施与 P2 审查

基线 `3fe9f405115eca030289d40fb6d4a21aee53760b`；上游参考 ZIP 声明 `ca5f872df2e7edfd800f545719d8870dbda0740d`，原始 SHA256 `3cab9466476a485abc47f64eb9350348509766565d27136bbb2c36322288ce18`。保持 Build295、正式分支、冻结验收及历史参考，不推送、不发布。此次为用户明确指定的专用业务独立上游改进，连接编辑器及通用 CarPlay 媒体不变。

## 任务台账（源码阶段，非设备验收）

|任务|状态|证据/边界|
|---|---|---|
|UPSTREAM-05a BMS 丢失断开与迟到回调|源码阶段通过|真实客户端+记录型 BLE 端点与实际 Core 模型；Apple 回调时序待验证|
|UPSTREAM-05b 前后台恢复/有限看门狗|部分实现|前台尝试恢复、暂停后有效数据通道单次4秒宽限；未新增 iOS 后台恢复授权、未改变连接/写入/首次数据时限|
|UPSTREAM-06a 手动4.3 Wi-Fi恢复|源码阶段通过|实际 loopback UDP、生产控制方法提取、Apple 原生媒体验收待执行|
|UPSTREAM-06b 重绑旧心跳保护|Wi-Fi-only 源码阶段通过|连续计数、清理旧 pending；BLE 导航重新开始仍归零，不能断言跨 BLE 会话所有迟到包均可区分|
|UPSTREAM-07 仪表推荐|证据边界确认，UI 未新增|现有提示保留；20字节应答不能区分4.3/5；匹配计数的24字节7寸类别可识别，仍需人工确认|
|UPSTREAM-08 软件编码回退|待 Apple 证据|上游 softwareOnly 在 Kove24Output/ProjectionDashboard 调用，非九号默认路径；保留硬件优先与同步丢帧保护|
|UPSTREAM-09 CarLink 网络/会话恢复|源码审查，实施待验证|本地 Direct 和上游 Direct 都以 cw_clink_close 等待最多3秒；上游独立 Vehicle 有 begin_close/wait_closed/is_retiring 退役机制，不是可直接替换的接口；现有音频/麦克风及画面统计不变|

## 实际生产修改

1. `App/ANTBMSClient.swift`：按 UUID 保留实际退役 CBPeripheral 对象，回调必须符合实际 disconnected 状态及对象归属。连接回调必须为正在等待的对象且实际 connected；同一次连接只接受一次。3秒（ANT/陆行）或8秒（其余 GATT）仅在实际 disconnected 时允许丢失回调的清理；仍连接/断开中不强制重连，复用原2/4/8/16/30秒退避。避免发现广播反复触发取消；停止保留未确认退役，蓝牙不可用清理，非所选设备已断开的记录可回收。已选择 GATT 且未主动暂停、未在扫描时，回前台可主动尝试连接；活跃通道记录恢复机会。保留已有 ANT 取系统已连设备、陆行重扫、只读请求检查、凭证、广播小哈、板型试用。CoreBluetooth 无请求 generation，本次只能通过真实状态、对象及等待标志减少风险，不能证明所有同对象同状态迟到回调可区分；系统一直不报告断开时不会强行连接。仍需真机回归。
2. `Modules/DerPlayCore/Sources/DerPlayCore/VehicleConnectionRecovery.swift`：原有超时和 backoff 保留。main tick 间隔≥4秒或回前台，若已有验证数据且其年龄>12秒，允许一次最多4秒的中断数据宽限，下一笔真实有效数据才可重新武装。不延长写入、初次数据、15秒连接时限，不修改 lastReadingUptime 或5秒新鲜数据规则，不放宽后台连接为无限等待。实际 iOS 被挂起时不承诺可运行。
3. `App/NinebotOutput.swift`：手动4.3 JPEG 模式在已有实际 Wi-Fi 地址提供器时复用原恢复流程，检查地址断开/变化、路由错误、EPIPE、RTCP超时、重绑后无答；启动重试用最新地址，取消后不再启动。保留1.5/3/5秒重绑策略，Wi-Fi-only重绑不重置计数，成功重绑清除旧 pending，匹配当前心跳才恢复并请求关键帧。已有 BLE 导航确认机制及归零保留，无地址提供器时的旧终止路径保留。未修改九号 packetizer、UDP 实现、编码器、KCP、CarLink 或 BMS 协议、凭证、公共连接编辑器与原生 CarPlay 媒体。

## 试验与证据边界

- `test_coarse_bms_provider.py` 编译实际完整客户端和真实 Core/只读模型，以记录型 BLE、空凭证模拟、禁用真实 DL crypto 的平台夹具执行。保留原小哈广播、试用、停止断言，新增 JBD 连接、重复连接回调、错误时点断开/失败回调、20次广播不得重复取消、实际经过8.1秒仍 disconnecting 不重连、已 disconnected 但未回调的恢复、前台及手动取消保护。模拟状态不是实际 CoreBluetooth 设备。初次新增测试使用不被真实发现规则接受的测试名称，改为 JBD 识别名称后通过；未放宽生产发现规则。
- Core `VehicleConnectionRecoveryTests` 3/3：原 backoff 和 timeout 及新增状态门禁/宽限、宽限不可延长、写入/首包/连接超时、数据年龄不变。
- `test_ninebot_wifi_rebind.py` 提取生产 open/recover/takeHeartbeat/确认/错误处理及 JPEG 控制 tick，实际 UDP socket 与真实 wire 代码，Linux 仅适配 POSIX API。模拟媒体、调度、KCP 非 JPEG 支路；手动推进重绑截止时间，不声称实际重绑时延。覆盖地址丢失、同地址重返、连续计数、旧应答拒绝、无答二次重绑及 BLE 导航门禁。首次应答夹具构造16字节请求而非实际20字节回包，修正后通过；生产解析不变。
- `Tools/Ninebot43Smoke.swift` 增加完整原生输出手动4.3回归，未执行成功：Apple SDK 缺失，`test_ninebot43.sh` 退出127。需要 Apple CI 和物理设备验证；Rust/VideoToolbox/CoreBluetooth/实际功耗无测试结论。
- 118项保护路径清单保持，只有经本轮审查的 ANTBMSClient/NinebotOutput 更新 hash，保留旧/新 hash 和证据；共享 Core 文件在清单外，由独立增量 Git 差异及实际测试记录。925项原始上游文件 CRC/SHA256 校验；156行正常协议差分一致。历史上游四件仍标记不可用，不替换历史证据。

## 本轮最终命令退出码

|命令/检查|退出码|
|---|---:|
|`bms-provider`|0|
|`boundary`|0|
|`core`|0|
|`ninebot-wifi`|0|
|`ninebot43-apple`|127|
|`swift-parse`|0|
|`test_audio_capability_admission`|0|
|`test_bms_mode_display_policy`|0|
|`test_carlink_picture_bridge`|0|
|`test_carlink_resources`|0|
|`test_carwithin_recovery_research`|0|
|`test_carwithin_reference_wire`|0|
|`test_connection_profiles`|0|
|`test_ninebot_discovery_cancellation`|0|
|`test_ninebot_picture_bridge`|0|

14项本地命令/检查退出0，1项 Apple 原生门禁因环境退出127；Core XCTest 3项包含在其中，不重复计数。非全量 Full CI。新增独立测试没有改动正式 CI 工作流。原38项正式任务不重新计数。下一步优先使用实际设备验证本轮恢复，再决定是否开展 P2 独立改进。
