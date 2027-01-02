# Build295 — 独立上游 UPSTREAM-04～09 研究与窄范围修复

基线：`da1d93b5497c1d06c3741c6e9762d27573fa87ab`；参考 ZIP 声明 `ca5f872df2e7edfd800f545719d8870dbda0740d`，原始 archive SHA256 `3cab9466476a485abc47f64eb9350348509766565d27136bbb2c36322288ce18`。保留原正式 Build295、验收候选与原参考分支。历史四文件仍为不可用，不重建证据、不修改历史来源检查。本轮独立开发仅修改 `App/NinebotOutput.swift` 的探测方法和 `App/DerPlay/UI/ReceiverViewController.swift` 的探测生命周期接线；不修改任何媒体帧处理、编码器、九号分包、BMS、CarLink、草稿数据或连接刷新协调器。共用控制器接线仍须 Apple SDK / 设备验收。

## UPSTREAM-04：九号发现取消（源码阶段实现）

证据：原 `NinebotOutput.verifyInstrument` 单次探测在后台工作队列占用固定控制 UDP 5013 至多约 0.6 秒，`DeviceAutoStart.invalidate()` 只使票据失效，不关闭 socket；`toggleReceiver()` 原先未取消探测。`NinebotOutput.Session.openTransport` 使用同一控制端口。实际 Linux loopback 两个独占绑定复现 EADDRINUSE；关闭前一个 socket 后第二个可立即绑定。不能推断该冲突已在实际 iPhone/车机发生或量化启动延迟收益。

窄范围引入参考包 `DiscoveryProbe` 的所有权/取消思想：加锁单次 open、取消标志、同步 close、取消后拒绝重新 open、返回前拒绝已取消的匹配回复。保留原精确档位、目标地址、随机计数、解析器、0.6 秒等待以及原 UDP socket 实现。当前九号端点只含一个目标；不新增扫描或自动换档。主线程持有当前九号探测；手动启动、停止、模式更新、关闭自动启动、定时器不再需要、进入后台及控制器释放时取消。票据仍由原任务 finish 释放，不提前允许第二探测；过期回调仍由原 generation 门禁拒绝。重复 cancel 幂等。未改动其他车型探测实现。`Upstream/CarWithin-ca5f872-boundary.json` 保留原 reviewedDerPlayCommit 和118个保护路径，仅独立更新本次授权的 NinebotOutput 哈希，增加旧/新哈希及证据记录。

`Tools/test_ninebot_discovery_cancellation.py` 编译真实生产探测方法、原 wire 源码及 UDP 实现；Linux 夹具仅适配 Darwin/Glibc 常量和 sockaddr 布局，不使用 socket mock。实际测试：取消前拒绝打开；20次探测期间端口冲突、取消立即重绑、迟到应答不返回成功、重复取消不关闭新 socket；4.3/5/7 寸匹配、5/7 寸错误类型拒绝。UI 调用位置为静态检查，不是实际 UIKit 行为。Darwin 测试若本机没有 127.0.0.2 loopback alias 需先在受控验收环境提供该地址；本轮仅 Linux 执行。测试首次编译遇 Linux `MSG_DONTWAIT` 类型差异，后首次运行夹具错误地用 JPEG 的16字节请求构造应答；已改成用实际 H264 heartbeat 格式及原请求计数构造20字节应答，最终通过，未改生产协议。连接刷新提取测试缺新调用夹具，增加可计数模拟并断言启动调用，原断言保留，整项复测通过。

## UPSTREAM-05：BMS 后台蓝牙恢复与看门狗（策略对照完成，移植待设备）

对比 `Sources/DerPlayProtocolCore/BMSExperience.swift`、`Modules/DerPlayCore/Sources/DerPlayCore/VehicleConnectionRecovery.swift`、`App/ANTBMSClient.swift` 与参考包 `BMSExperience.swift`、`ANTBMSClient.swift`。本地通过 BLECentralTransport/GATT 模块管理回调、队列和重连。ANT/陆行允许3秒后放行断开等待，其余家族等待回调；已编译实际本地状态模型复现其他家族等待100秒仍不解除。旧数据12秒中断门禁不区分 main loop 暂停。上游增加其他 GATT 家族8秒上限、后台只对系统已知设备尝试重连、前后台处理及 watchdog：main loop 和有效数据同时间隔≥3秒时授予一次4秒响应宽限；后台 .connecting 时不判15秒连接超时。实际编译上游 `BMSLinkWatchdog` 与本地 VehicleConnectionRecovery，对照验证宽限到期、重新获得有效数据后重新武装、后台连接1000秒仍不超时、前台取消该例外。上游 `handleForeground` 会重置连接时间；纯模型测试不覆盖实际回调。风险：不能只移除 disconnecting 标记，否则旧 didDisconnect 可能被同一 CBPeripheral 新会话消费；不能把过期数据显示为新鲜或无限暂停所有错误。建议独立 BLE 仿真及真机复现，验证迟到断开/不同设备切换/前后台/只读命令，再有限引入。未修改 BMS 源码或安全边界；不恢复投屏叠加。CommonCrypto、CoreBluetooth、实际电池解码/后台验收仍待 Apple。

## UPSTREAM-06：九号 Wi-Fi 恢复（差异确认，待验证）

`NinebotOutput.Session` 已有 5/7 寸和需 BLE 导航的 4.3 寸的 Wi-Fi / RTCP 恢复、延迟1.5/3/5秒、恢复后清理 pendingHeartbeats；保留原 KCP 统计、关键帧恢复和 BLE 导航确认。参考包将 Wi-Fi 地址变化/路由错误/RTCP 超时恢复扩展至手动 Wi-Fi 4.3 寸，并在 Wi-Fi-only 重绑保持心跳计数；BLE 新导航仍从零开始，避免旧 ACK 与新计数重合。现有 `Tools/Ninebot43Smoke.swift::testReconnect` 验证 BLE 确认前禁止恢复、JPEG 计数归零、5寸同地址/不同地址重绑及 broken pipe；需要 Apple SDK，未运行。上游也未消除所有 JPEG 首次绑定失败差异。候选验收：模拟同地址恢复、换地址、无地址、迟到旧 ACK、BLE 导航确认前无发送、手动4.3无 BLE恢复、用户停止无重连。没有证据支持现在改变 4.3 终止语义，不修改。

## UPSTREAM-07：仪表档位（协议能力边界已确认）

真实 20 字节普通应答同时用于4.3和5寸；7寸为24字节含 KCP conversation。上游 `identifyInstrument(jpeg:)` 需要调用者提供 JPEG 线索，普通应答时返回所尝试的档位，而非证明物理尺寸。`showInstrumentSuggestions` 也同时给出4.3与5寸选项；不能据此自动换档。本轮 loopback 验证原精确探测可接受三种相符应答、拒绝普通/七寸错误类别。保留用户选定档位与原解析器，不恢复已取消的理论能力推断。若需未来建议，只能已知目标、匹配计数且明确让用户确认。

## UPSTREAM-08：软件编码（静态评估，实际性能待设备）

参考 `App/NinebotH264Encoder.swift` 新增 `softwareOnly`，在支持版本以 VideoToolbox 禁用硬件加速标志创建；具体 `softwareOnly:` 调用位于 `Kove24Output.swift` 的硬件失败候选重试与 `ProjectionDashboard.swift`，并非 `NinebotOutput` 的默认调用。上游删除本地同步 `.frameDropped` 保护，不能整文件替换。本地已有必要编码与同步丢帧处理，仍硬件优先/兼容直通。没有 VideoToolbox、CPU/功耗/发热/编码时延或目标仪表兼容证据，不加入软件编码模式，不恢复已取消投屏叠加。未来仅在真实硬件编码撤销/故障时测试候选，比较输出 SPS/IDR、丢帧、时延、功耗和恢复；软件不可用时继续原路径。

## UPSTREAM-09：CarLink 独立差异（接口审查完成，未移植）

实际 `extern "C" fn` 声明集合：本地统一 Native 12，上游 Direct 6、Vehicle 9。Direct 6个名称均存在本地，本地额外 `cw_clink_aac_format`, `cw_clink_aac`, `cw_clink_voice_format`, `cw_clink_voice_packet`, `cw_clink_request_mic`, `cw_clink_picture_snapshot`。Vehicle 为独立 `cw_vehicle_*` 接口，含 begin_close/wait_closed/is_retiring。符号名称交集不是 ABI 签名或行为等价。上游还包含 `CarLinkBootstrapGate`、`CarLinkNetworkLease`、`CarLinkStartupPreparation`，可用于后续 BLE 引导顺序、迟到回调、地址变化、关闭等待的独立研究，但依赖路径与本地现有 OpenXPlay vendored 实现不同，必须保留本地 AAC、PCM、麦克风 owner、会话代际和画面统计。无 Cargo / Apple SDK，不编译 Rust、不新增 Vehicle 模式、不迁移认证或网络凭证。现有 CarLink C ABI mock、资源及媒体行为回归通过，非真实 Rust/设备证明。

## 实际回归（Linux）

两项新增脚本均退出0：`test_ninebot_discovery_cancellation.py`、`test_carwithin_recovery_research.py --archive /path/CarWithin-main.zip`。后者编译真实策略片段并比较实际 C ABI 声明，非完整 BLE/Rust 执行。13项扩展命令最终全部退出0（12项首次通过，连接配置提取夹具修复后复测通过）：`test_ninebot_picture_bridge.py`、`test_carlink_picture_bridge.py`、`test_carlink_resources.py`、`test_bms_mode_display_policy.py`、`test_coarse_bms_provider.py`、`test_connection_profiles.py`、`test_audio_capability_admission.py`、`test_startup_progress_wiring.py`、`test_autonomous_runtime_integration.py`、新版上游边界带ZIP及反例、新版 wire 差分、Ninebot XCTest 7项、VehicleConnectionRecovery XCTest 2项。另单独执行 `DiscoveryAudioTests.testAutoStartArbitratesStaleProbesAndManualStop` 1项退出0（避免只按不存在的 DeviceAutoStartTests 类过滤）；连接刷新专项独立复测退出0。新增测试不修改正式 CI 工作流；未执行双架构 Full CI、正式 IPA、Apple Swift 类型检查、BLE 真机、实际编码性能及车机验收。

本轮仅UPSTREAM-04源码阶段完成；05、06、08待实际设备/性能证据及独立移植决定；07不自动换档（边界明确）；09完成声明级审查，潜在改进仍待独立验证。原38项不重新计数，不升版、不推送、不发布。正式验收仍以实际候选源码及真机证据为准。

## 后续检查点（恢复专项）

UPSTREAM-05/06 已开展后续窄范围源码修改及本地验证；详见 `Build295-CarWithin-Recovery-Implementation.md`。本文件上述内容为前一检查点的真实历史，不将当时未实现的项目倒改为通过。
