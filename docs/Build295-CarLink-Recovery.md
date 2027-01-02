# Build295 — UPSTREAM-09 CarLink network and session retirement

基线 `a0fa86cef3bf8f135199d02ba05e1ac9cfe87af0`。参考 CarWithin 上传 ZIP `ca5f872df2e7edfd800f545719d8870dbda0740d`（ZIP 注释，非独立远程验证）。保持 Build295，不发布、不推送。只针对已审查的 CarLink 生命周期修改，连接编辑器、BMS、九号及其他生产源码保持原样。

## 任务状态

|任务|状态|
|---|---|
|UPSTREAM-09a 网络地址与旧事件保护|Swift 源码/模拟平台验证通过，真机待验收|
|UPSTREAM-09b 原生退役及重新打开门禁|已修改 Rust 外壳，静态顺序检查通过；Rust 编译与实际关闭待验收|
|UPSTREAM-09c 自动重连、BLE 引导与关闭性能|待独立设备证据；不自动猜测目标地址，不引入后台无限重试|
|UPSTREAM-05 BMS 真机回调与前后台|待验收，保持上一轮|
|UPSTREAM-06 九号4.3手动 Wi-Fi 真机|待验收，保持上一轮|
|UPSTREAM-07 仪表推荐|部分审查，保留既有人工确认|
|UPSTREAM-08 软件编码回退|待 Apple 性能及兼容性证据|
|双架构 Full CI|未执行|

## 实际修复

- `App/Protocols/CarLink/CarLinkDirect.swift`：启动时再读实际 Wi-Fi IPv4，必须与本轮绑定地址一致；在现有16ms原生事件轮询中至多每秒检查一次地址。变化立即使本轮退役（以检测时刻为准），连续缺失从首次观测起3秒后退役，短暂缺失后恢复原地址允许继续。终止后提示加入可访问的 Wi-Fi，需手动重新启动；不自动猜测网关、车机身份或 BLE 网络引导，不保证同地址换网能被识别。UUID 绑定轮询及每轮事件处理，防止指针复用；先清理 Swift handle、配对、麦克风、媒体格式及计数，再执行关闭和触摸释放。失败后的事件、视频、麦克风请求拒绝，保留原有错误和 Ended 处理；不改变有效会话的 AAC、PCM、H264、触控格式或统计。
- `App/Protocols/CarLink/CarLinkRelay.swift`：Network ready 只触发一次 hello 和接收链；停止先解除旧对象归属、清理缓存再通知触摸释放。继续用 NWConnection 对象身份拒绝旧 state、receive、send completion，避免污染新连接的 pendingBytes。没有新增 relay 自动重连或修改 OXP-Wire。
- `App/Protocols/CarLink/Native/src/lib.rs`：现有 `cw_clink_close` 会等待最多3秒却忽略布尔结果。借鉴上游 Vehicle 的 RETIRING 概念，保留超时会话所有权，由进程级锁串行化 open/close、检查 `await_closed(Duration::ZERO)`；旧生命周期未确认关闭则拒绝新建，后续 open/close 清理已关闭对象。保留12个原有 C ABI 和协议资源；未引入新版独立 Vehicle 接口。仍然同步等待最多3秒，未迁移到异步关闭。`await_closed` 只反映现有 `opened` 标志，不能证明每个媒体线程与 socket 都完成退出；若旧生命周期一直不结束，则宁可拒绝新的 CarLink 直连。原生编译、实际关闭、长时间资源测量与并发启动测试均待执行。超时对象在下一次 open/close 才尝试回收。
- 更新118项专用保护清单的三个经批准文件哈希及旧/新差异证据，其他115项不变，原上游925项清单不变。保留旧历史证据不可用状态。

## 验证边界

`Tools/test_carlink_session_recovery.py` 编译实际完整 Swift Direct/Relay 类，使用模拟 C ABI、Network、PCM/视频参数平台类型，并在串行队列执行。模拟 ABI 故意复用同一指针，覆盖：启动地址缺失，正常启动，关闭幂等，旧配对ID、旧轮询拒绝，模拟退役忙拒绝打开，恢复后打开，短暂地址缺失及3秒持续缺失（手动时钟），实际轮询处理地址变化，故障后音视频及事件拒绝，Ended关闭及健康重启，Relay 重复 ready、旧 state/send/receive 回调、队列计数与停止顺序。Rust 仅结构顺序检查，模拟 nativeBusy 不表示运行了真正 Rust 门禁。无真实车机、Wi-Fi 或实际 Apple media 运行。没有新增正式 CI 工作流门禁。

## 最终独立测试退出码

|命令|退出码|耗时秒|
|---|---:|---:|
|`test_carlink_session_recovery.py`|0|6.64|
|`test_carlink_picture_bridge.py`|0|8.71|
|`test_carlink_resources.py`|0|2.43|
|`test_connection_profiles.py`|0|28.96|
|`test_output_resource_retirement.py`|0|20.28|
|`test_audio_capability_admission.py`|0|3.45|
|`test_ninebot_picture_bridge.py`|0|4.04|
|`test_bms_mode_display_policy.py`|0|1.55|
|`test_carwithin_recovery_research.py`|0|2|
|`test_carwithin_reference_wire.py`|0|7|
|`test_projection_key_routing.py`|0|1.43|
|`test_output_passthrough_audit.py`|0|1.58|
|`test_carwithin_reference_boundary.py`|0|2.09|
|`test_derplay_build_version.py`|0|17.51|
|`test_browser_run_retirement.py`|0|21.99|
|`test_browser_native_pcm_path.py`|0|3.89|

两项上游脚本首次误漏 `--archive`，退出2；补原始 ZIP 参数复测退出0。其余命令退出0。16项最终定向测试通过；非 Full CI。上游文件925项、保护118项、九号156行差分输出仍一致。Swift 语法解析及 Git diff --check 通过。Linux 无 Cargo/rustc、Apple SDK/Xcode；本轮未执行 Rust iOS 编译、双架构 Full CI、实际设备配对/重连、BMS/九号真机、软件编码、性能/功耗测量。保留原38项正式任务统计。

## 真机下一步

1. 两架构 Full CI，开启 CarLink Native，确保 Rust wrapper 可编译和链接；记录 Run ID/提交/IPA，不将此模拟测试作为编译证明。
2. 同一车机重复停止/启动、PIN 界面主动停止、播放中 Wi-Fi 消失及换 IP、故障后重新启动；观察旧连接是否仍占端口，原生关闭耗时与内存，确认触摸释放、配对与麦克风归属。
3. 真机核验 CarLink AAC/PCM、H264 及输出统计；只在可复现的旧会话关闭问题仍存在时审查异步退役与线程 join。保留 BMS/九号的真机恢复项目，不新增未授权设备策略。
