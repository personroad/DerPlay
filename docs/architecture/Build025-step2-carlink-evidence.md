# Build025 第2步补齐：CarLink 实际完整画面写入统计

基线仍为 0.9.9 Build024 Hotfix1 `4f0dc5eb500af7d12b4278b7d919f244406a8c90`。继承第1、2步累计增量；开工时逐字节核对原阶段包44/44个变更文件一致。本文更新 Build025-step2-output-evidence.md 中 CarLink 尚未接入的历史状态。未修改版本号，未提交、未推送；仍是累计阶段包，不替代最终完整 Build025。

## 实现证据

- Rust `RtpPath.emit` 在现有 muxer 完成后、确认单元未超限时附加一个可选的只读图片元数据（revision、实际格式、宽高）；不改变原 AU/TS/RTP、队列、发送顺序、PTS 或等待规则。
- 仅包含真实 VCL 的 live AU 附带元数据。格式来自 Rust `VideoFormat::create` 已解析的 AVC/HEVC config，并与实际 muxer codec 匹配。音频和原有占位视频不计入实际 CarPlay 画面；无 VCL、被丢弃的单元不计数。未新增 HEVC 协议支持，现有 iOS CarLink 入口仍只提交 H.264。
- `RtpSender::run` 在原有逐包 `write` 后，只有全部非空 RTP 包均返回 `Ok(true)` 才记录一次完整画面。`Ok(false)`（提前拒绝）、错误、部分写入均不记数。`Emit::Late` 只是尚未完成，直到真正写完才记数。旧 `ClinkStatistics`、`Emit` 语义、超时和错误行为保持原样。
- 仅在相同会话修订和真实 playing 状态下读取；会话退役、链路 stalled、格式/修订变化或2秒无新成功画面返回未知。1秒统计窗口；时间为 Rust 单调时间，仅用于统计。无新的媒体时钟、视频缓存、补帧、丢帧、转码、认证、音频或网络协商变更。
- `cw_clink_picture_snapshot` 是本地 C ABI（不属于车机协议），返回已完成画面证据；Swift 在原 receiver 队列读快照，`CARLINK_DIRECT` 未编入时返回 nil；失败会话及无有效证据返回 nil。首页已由原 unavailable 改为 CarLink 实际统计路由。仅表示发送端 TCP 写入成功，不代表车机 ACK 或解码显示。
- 现有71个可选菜单条目按已有模式/车型路由静态覆盖，自定义预设沿用原 三种 engine 映射。动态实际帧率/尺寸和设备兼容性仍须正式编译及实车验证。

## 实际执行验证（当前 Linux 容器）

- 28个累计变更生产 Swift 文件分别启用/禁用 CARLINK_DIRECT 语法解析均通过（56次解析；不是 Apple 全量类型检查）。
- 9个 Python 回归入口实际返回0：CarLink C ABI/Swift 精确 reader（模拟 C provider），CarLink pinned资源，输出统计（19项模型断言及71个模式静态覆盖），九号真实 KCP C/Swift（模拟 UDP socket），KCP numeric/UBSan，Build018 system audio，BMS显示隔离，Build020 FIFO，Build021语义检查。
- 实际 `swift test`：DerPlayNinebotProtocol 7/7、DerPlayKoveProtocol 5/5、DerPlayVehicleProfiles 4/4。共16/16。实际 KCP Swift 类链接生产 ikcp.c 并运行；验证序号回绕、入队/拒绝不计数、完整重传成功和重复发送不计数。
- Git差异、workflow YAML及shell语法通过。前一阶段原始测试日志留存，并非本阶段全部重跑。精简交接包缺原始上游manifest/归档问题仍在，不宣称已闭环来源审查。
- Rust `cargo test --locked --manifest-path App/Protocols/CarLink/Native/Cargo.toml --lib picture_tests` 当前实测无法启动（cargo: command not found）；新增3个 native Rust tests（全部/拒绝/失败/音频/修订、late、测量及过期）接入原 CarLink full CI。Xcode 同样无法启动（xcodebuild: command not found）；完整 Apple SDK 类型检查、所有专用输出生产类编译、Rust静态库编译和实车验收未完成。CI 后续必须显式启用 carlink_native=true 和 full；不推送远程。

## 更新的衔接台账（不是新增正式任务）

| 编号 | 状态 | 证据/后续 |
|---|---|---|
| 01–02 | 阶段完成 | 基线及前阶段增量核对 |
| 03 | 源码完成 | 五种通用模式 BMS 画面隐藏 |
| 04 | 部分 | 本地保护性回归通过，Apple/实车待验 |
| 05–07 | 源码接入覆盖、部分 | CarLink 最终完整写入统计源码接通；71菜单静态覆盖；Rust/全量Apple/实车待验，暂不标全绿 |
| 08 | 源码完成 | 首页统一输出统计 |
| 09 | 不调整 | 原帧率选项、名称及机制保持 |
| 10–11 | 持续保护 | 原生动态帧率/直通与 Build018 音频保护未改；已执行本地保护回归 |
| 12 | 待确认 | 缺 Hotfix1 正式编译日志；不能以本轮源码解析替代 |
| 13–14 | 未闭环 | 缺最新实际编译与车机诊断，未修改首次连接或画布协商 |
| 15 | 待执行 | 未提交、未推送、未生成最终完整包；当前累计阶段增量可独立恢复 |

后续先完成 Rust / Apple 编译验证，再处理第12–14项（Hotfix1编译证据、CarLife首次连接及亿连首次画布实际日志）。原38项正式台账保留不增减，不恢复取消的任务。
