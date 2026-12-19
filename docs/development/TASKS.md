# DerPlay 当前任务总台账

Build144 为已恢复源码基线；Build145 开发检查点以 7169f21 为祖先，从完整第二次交接的 20831a8 接续，正式候选门禁仍待验收。Build142 Fix2（#50070175650）为已通过 Apple Silicon full 的迁移基线。以下 71 项沿用业主确认的管理范围；A–L 为架构主线，F03–F06 为产品需求，其余为管理编号。跨项依赖不等于重复开发。状态：待办、部分、本地验证、外部验收待定；只有实际证据满足验收才能关闭。优先级依赖：T/CI/A–L 先行，性能与稳定性并行，底层通过后 F03/F04，再 F05/F06，最终产品验收。旧产品回滚归档取消，独立引擎兼容/失败隔离测试保留。

## T · 底层技术债（14）

| ID | 优先 | 任务 | 状态 / 关闭条件 |
|---|---|---|---|
| T01 | P0 | SDK Library Evolution | Build143 已开启 Apple SDK 生产配置；本地配置和 distinct SDK 试验通过，实际 Apple 待验收 |
| T02 | P0 | NativeBoundary Library Evolution | Build143 Xcode / standalone 生产配置已开启，本地工程图通过；Apple 待验收 |
| T03 | P0 | CarWithin 引擎 ABI 稳定性 | Build142 Fix2 Apple 周期通过；Build143 epoch 1 重新编译历史 Provider 周期待 Apple；拒绝 legacy binary |
| T04 | P0 | API/ABI 基线管理 | Build143 epoch 1 及 production ABI 硬门禁已实现，本地正反例通过；Apple descriptors 待验收 |
| T05 | P0 | 新旧引擎及 SDK 二进制兼容 | Build143 不同源码/二进制同 Linux 工具链 common API 4/4，通过；Apple 和跨工具链待验收 |
| T06 | P0 | 跨 Swift 工具链兼容 | 待办：明确支持矩阵、接口导入与实际链接 |
| T07 | P1 | MainActor 并发安全 | Build142 Fix2 Apple 与 Build143 本地严格并发回归通过；本候选 Apple 及设备待验收 |
| T08 | P1 | KCP 整数及溢出 | Build142 Fix2 Apple 与 Build143 本地 Clang/UBSan 通过；本候选 Apple 与真仪表待验收 |
| T09 | P1 | 内存泄漏 | 待办：反复启停、长时 RSS、Instruments/对象释放 |
| T10 | P1 | 线程安全及资源生命周期 | 部分：generation/回调保护；竞态、清理全链路 |
| T11 | P2 | 音频旧 API | 部分：已确认 `MPVolumeView.showsRouteButton` 已弃用，独立 `AVRoutePickerView` 已承担路由选择；`MPVolumeView` 仍是受支持的系统音量滑块，Apple 未提供等价的“仅隐藏其路由按钮”替代，暂保留属性并跟踪告警；真机回归待做 |
| T12 | P2 | AppIntents 元数据 | 部分：审查非 AppIntents 框架告警，真实目标级证据 |
| T13 | P3 | 未修改变量等警告 | 本地已改；Apple warning 核对 |
| T14 | P1 | 编译警告基线 | Build143 已加入未知枚举分支与 production ABI 警告硬门禁；Apple 实际诊断待 CI |

## A–L · 核心架构（12）

均有既有实现，整体最终验收未完成。不要重写成熟模块。

| ID | 主线 | 关闭条件 |
|---|---|---|
| A | DerPlayCore 自主核心 | 唯一全局会话/资源/数据协调，真实装配 |
| B | 统一 SDK | 最小稳定公开契约、真实独立消费 |
| C | CarWithin 独立引擎 | 完整成熟能力、独立运行及替换兼容 |
| D | 生命周期 | 启停/重连/失败及资源释放，旧回调无效 |
| E | 音视频/触控路由 | 双屏/流控/真实 PTS/坐标与同步 |
| F | 车辆输出 | 既有输出、编码与资源行为保护 |
| G | 车辆协议 | 既有车型/协议真实验收，不新增无授权协议 |
| H | BMS | 真实 BLE/BMS 数据、凭据及独立生命周期 |
| I | Application/宿主 | 原版 UI/设置/布局及原有功能完整 |
| J | 同一所有者双仓库同步及升级 | 来源锁、差异审查、兼容/失败隔离；无旧产品回滚包 |
| K | 测试验收 | 可移植、完整 Apple、实际设备/性能 |
| L | 交付及接管 | 单 ZIP 当前源码、有效文档、证据、自动部署 |

## CI · 工程效率（15）

| ID | 任务 | 状态 / 关闭条件 |
|---|---|---|
| CI01 | Intel/M 芯片自由选择 | 已接入，当前版本双 runner 实际验收待定 |
| CI02 | quick/full 分离 | 已实现，保持所有 full 门禁 |
| CI03 | Linux 独立回归并行 | 既有真实 CI 证据，当前回归待 Apple CI |
| CI04 | quick 单 APP 构建 | 既有真实 CI 证据，保持 |
| CI05 | Xcode 原生缓存 | 已接入，真实 cache hit/耗时待测 |
| CI06 | Actions 跨运行缓存 | 已接入，上传/恢复成本及正确性待测 |
| CI07 | 缓存隔离及失效 | 本地逻辑验证；实际架构/工具链失效 |
| CI08 | Swift 增量编译 | 待办：同源码及小变更冷/热对比 |
| CI09 | CarWithin 独立产物复用 | 待办：严格来源/ABI/toolchain/hash 门禁 |
| CI10 | SDK/共享模块复用 | 待办：验证依赖图及签名/架构 |
| CI11 | full 消除重复构建 | 待办：完整验收范围不缩减，产物来源一致 |
| CI12 | 编译耗时与模块分析 | 已接入 timing summary，实测定位 |
| CI13 | 心跳及资源监控 | 已接入 30s 监控，实测诊断 |
| CI14 | 双 runner 性能/排队统计 | 待办：分别记录排队、执行、缓存与编译 |
| CI15 | 重复任务与异常诊断 | 部分：精确 SHA、祖先关系与安全取消；Windows/CI 实测 |

## R · 运行性能（10）

| ID | 任务 | 状态 / 关闭条件 |
|---|---|---|
| R01 | CPU 占用及优化 | 待办：固定场景实测、瓶颈证据 |
| R02 | 内存及增长趋势 | 部分：周期观测；长时与启停基线 |
| R03 | 功耗及设备温度 | 待办：真实设备采样 |
| R04 | 帧率及丢帧率 | 待办：源/输出统计，真实仪表 |
| R05 | 端到端延迟 | 待办：明确测量方法与设备记录 |
| R06 | 音画同步 | 待验收：场景与长期漂移 |
| R07 | 编解码与零拷贝 | 待研究：仅有真实瓶颈才修改 |
| R08 | 长时运行稳定性 | 待验收：连续运行、断线恢复 |
| R09 | 后台及系统资源回收 | 待验收：多次前后台、系统中断 |
| R10 | iPhone 型号性能基线 | 待办：真实型号/OS/配置矩阵 |

## F · 产品功能（4）

| ID | 优先 | 任务 | 状态 |
|---|---|---|---|
| F03 | P0 | 系统旋转及 Fluid Zoom | 排期：底层通过后按 PRODUCT 真实验收 |
| F04 | P0 | 统一原生音频管理 | 第三次接管已推进 SETUP 暂存、原生格式诊断、浏览器精度与停顿恢复、会话/保活、车把及 CI 证据。见 [54项检查点](F04-CHECKPOINT.md) 与 [第三次增量](F04-TAKEOVER-INCREMENT3.md)。Build145 Apple Silicon full 通过；用户安装成功，本机/浏览器/CarLife/亿连音频切换均失败（开关开启）。Build146 路由修复第一增量：取消主动扬声器覆盖，CarAudio 本机回放保守隔离；第二增量：本地接收音频声明与输出偏好解耦、活动双工会话保护、保活混音限制及诊断；待 Apple 编译及真机复验。 |
| F05 | P2 | 无线亿连通用直连 | 排期：真实握手和直连验收 |
| F06 | P2 | ICCOA Carlink 通用直连 | 排期：真实握手和直连验收 |

仅这四项产品开发；A05、F02 不恢复，其他旧功能待办不导入，既有功能保护照常。

## V · 产品保护与最终验收（16）

| ID | 门禁 | 当前验收 |
|---|---|---|
| V01 | 完整继承既有 CarWithin 功能 | 待完整产品/设备验收 |
| V02 | 完整继承既有设置 | 待完整设置及行为验收 |
| V03 | DerPlay 原有 UI 与交互 | 待真实 UI 设备验收 |
| V04 | 布局/全屏/OEM 等既有能力 | 待真实 UI/坐标验收 |
| V05 | 车辆协议及车型配置 | 待真实车机验收 |
| V06 | 现有 BMS | 待真实外设验收 |
| V07 | 来源及所有权 | 本地通过，当前交付复验记录见 Evidence |
| V08 | Bundled/Absent/Prebuilt/Standalone | Build142 Fix2 四模式 Apple 通过；Build143 工程图通过，真实四模式待 full |
| V09 | 独立引擎升级及替换兼容/失败隔离 | Build142 Fix2 实际周期通过；Build143 epoch 1 重编译周期待 Apple；拒绝 legacy binary，取消旧产品回滚归档 |
| V10 | Intel 完整 Apple CI | 待验收 |
| V11 | Apple Silicon 完整 Apple CI | Build142 Fix2 已通过；Build143 待验收 |
| V12 | Windows 一键部署 | 待真实 Windows |
| V13 | IPA 完整性及签名安装 | Build142 Fix2 日志显示未签名 IPA 已交付；Build143 待 IPA/合法签名 |
| V14 | 真实 iPhone | 待验收 |
| V15 | 真实车辆及仪表 | 待验收 |
| V16 | 运行性能与长期稳定性 | 待实测基线及验收 |

## 当前接续动作

取得 Build144 完整 Apple CI，检查生产 epoch、distinct SDK 与独立 Provider 周期、实际告警；再推进音频/API 和资源生命周期、独立编译复用。缓存验证需要 quick 冷/热对比；full 不能证明 quick 缓存。遇真实环境阻塞，记录原因并推进其他可执行项。每项关闭需记录 commit、测试命令/设备、结果和证据，不将计划当完成。

### Build144 · T03 / T14 待 Apple 复验

Build143 Intel full #50188113682（51a32417）来源、产品保护和四种链接通过，历史 Provider SDK 路径精确检查失败，IPA 跳过。Build144 统一按 stage 解析后的根目录匹配唯一 SDK 依赖，新增别名和拒绝用例。三处 ProjectionOutputAdmission 未知值按 skip 处理。未改 ABI epoch 或引擎源码。按新 SHA 先 Intel full 后 Apple Silicon full，检查 Provider 周期、实际 ABI、IPA。音频及 AppIntents 警告仍待处理。交付清单及 Evidence 记录实际提交与本地验证。

### Build146 Increment3
- C05/C06 部分：监听路由变化，隔离旧播放回调，恢复时重建播放图；CarAudio 无声及物理/虚拟识别仍未解决。
- I06/I07：四模式真机失败，待 Apple 编译及复验。

### Build146 Increment4
- C03/C04/C05：兼容的 playback/playAndRecord 会话跨 RTP 流间隙保留系统 mode/options；仅不兼容类别才重新配置。保留现有 CarAudio 回环保护和公开 ABI。此策略可能保留双工类别较久，需真机验证蓝牙、电话和恢复。
- 本地：verify_projection_audio_policy、test_audio_session_dispatch（实际 Swift 队列/恢复门禁）、test_audio_capability_admission、source lock 通过；Apple Full、真机、历史 Provider 二进制周期未运行。C06 无声及物理/虚拟识别仍阻塞，T11 未改。

### Build146 Increment5
- F04 C03/C04/F04: local RTP stream leases now survive playback suppression; individual stream retirement does not deactivate the full media session.
- F04 E/F: authenticated private input requests microphone independently of local replay, duplex activation follows permission and is cancellable.
- C05/C06/D01 remain blocked on virtual route output and device evidence; interruptions, T11 and Apple build remain open.

### Build146 Increment6
- Native local playback now retires its graph on interruption and honors shouldResume denial for the lifetime of the stream. Browser forwarding remains independent. Microphone interruption and cross-stream denial remain open; no claim of physical route recovery.
- CarAudio silence, route identity, T11 and Apple/device acceptance remain blocked.

### Build146 Increment7
- Shared media-session interruption gate survives RTP replacement. Private capture is cancelled on interruption and requires a fresh negotiated stream; automatic microphone resume is intentionally not implemented. Browser forwarding remains independent.
- CarAudio silence and physical/virtual identity remain unresolved; no Apple build or device acceptance claimed.

### Build146 Increment8（当前开发分支）
- C03/C05：双工 `playAndRecord` 会话现在显式允许 A2DP 输出；HFP 仅在本次激活需要麦克风时准入，兼容会话保留 mode/options。
- A04/C05：新增系统路由变更原因、category/mode/options、当前 input/output port type、声道数、available input port types、sample rate 诊断；不记录 UID 或设备名称。
- 本地回归：route policy、共享音频会话/中断状态、64 组能力组合、2304 组隐私与路由判定、PiP 租约、浏览器 PCM 全样本及便携 native-link smoke 通过。
- 仍阻塞：CarAudio 的虚拟/物理身份无法仅凭公开端口类型可靠区分；原 UFR150 VVL 记录证明 `.playAndRecord` + speaker override 会导致媒体 102 被系统秒拆。CarAudio 静音不是本轮已修复项；Apple Full 与设备复验未执行。

### Build146 Increment11
- C05/D01/F04: retire stopped native playback graph before queue admission; rebuild on next admitted packet; clear retired feedback.
- E03/F04: retire microphone capture on converter input format mismatch; fresh negotiation required.
- Source commit: 2ddd302395bbfdfe260cee8d1933697587e94ddf。CarAudio suppression remains; physical/virtual identity and actual output unresolved. Apple Full and device acceptance NOT RUN.

### Build146 Increment12 — revised F04 direction
- B01/B02 (revised task IDs): local-only same-device startup no longer advertises audio. External selection remains startup intent, not connected readiness.
- C01–C04: retain global preference; imported vehicle preset ID supports separate persisted audio override, read before negotiation. Other device identities and live readiness/re-negotiation remain open.
- D07/D08: replace physical/virtual identification goal with source/sink isolation; existing suppression remains, silence not resolved.
- Preserve required instrument exceptions pending device evidence; Apple Full and device tests not run.

### Build146 Increment13
- C03–C07: extend pre-negotiation device preference to explicitly selected ThinkerRide BLE peripheral UUID; preserve imported preset namespace and precedence. No IP/name inference; other protocols still pending.
- B01/B02: explicitly restrict local external-output admission to local source mode; retain remote-source receiving and dedicated iPad sender behavior.
- Six independent regression scripts and Swift parse passed. Actual connected-sink readiness, dynamic renegotiation, CarAudio silence, Apple Full and physical device validation remain open.

### Build146 Increment14
- F04 C03/C04: playback activation no longer withdraws projection-owned HFP while a separate capture may be active. Only successful full-session deactivation permits removal on subsequent playback activation. Background lease can defer retirement; aggregate capture leases remain open.
- F04 B01/B02: extract actual preflight mode/port decision into shared host policy; 20 Swift combinations tested. Listening port is not receiver readiness; dynamic declaration/withdrawal remain open.
- Six parallel local regression scripts, Swift parse and provider source lock passed. Apple Full and device tests not run.

### Build146 Increment15 — sink-aware local admission and browser subscription retirement
- Revised F04 B02/B05/D07/G01/M01–M04: same-device source no longer declares audio merely because a video-only output is selected, or browser video is selected with phone sound. Remote-device receiving remains unchanged; documented forced instrument exceptions remain. Browser audio still uses pre-negotiation intent, not live readiness. Native iOS routing and control-center behavior require device verification.
- K06/N03/M02: browser PCM delivery now captures a subscription epoch before packet construction and rejects queued packets if the subscriber set changes before send. This prevents old packets reaching a newly subscribed viewer or a viewer that opted out and back in. Conservative drop on any subscriber-set change.
- O01/O03/O04: 80 actual Swift sink-policy combinations and actual browser packet queue retirement fixture added; seven local scripts passed, Swift syntax parse and provider source lock passed. Apple Full, real devices, live capability renegotiation and final silence resolution remain open.

### Build146 Increment16
- N03/N04/K06: bound pending browser PCM work to 32 packets before network queue dispatch; discard after 250 ms queue age; release reservations even on retired subscriptions/media. Actual extracted Swift fixture tests saturation, expiry and recovery.
- J/privacy: remove persistent route UID and port name from provider diagnostics, retain port type and channel count. Provider source revision and lock updated.
- Eight local regression scripts passed. No live declaration/withdrawal, Apple Full or physical device acceptance; queue thresholds require real device tuning. No claim of silence resolution.

### Build146 Increment17
- C01–C04: global preference is no longer displayed as forced-on or locked when a required instrument is selected. Device-scoped changes remain locked for forced instruments, missing/stale identities or noneditable connections; the global setting still applies to other targets. Chinese/English UI explains the exception and next-connection semantics. 96 actual Swift switch-state combinations tested.
- M02/K06/N03: replace global browser subscriber epoch with independent viewer admission epochs. Queued PCM reaches only viewers continuously subscribed since packet reservation; unrelated join/re-subscription no longer interrupts stable viewers. Existing 32-packet/250ms bounds retained. Actual Swift packet fixture covers two viewers and re-admission.
- G/N04/K06: both browser players retire scheduled sources only for the affected stream on format change or backward clock reset of at least 250ms. Other streams continue; existing PCM precision and pause/seek behavior preserved. Node tests exercise both actual player implementations.
- Ten local regression scripts, Swift syntax parse and provider lock passed. Live LAN test invocation without host exited 2 (requires running receiver; not a transport result). No Apple Full, device route acceptance or dynamic protocol capability update. The 250ms backward reset threshold preserves the previous discontinuity classification, not device-measured tuning. Remaining: verified live readiness/negotiation, broader stable device identity coverage, physical route acceptance and aggregate capture leases. No full 110-item revised numbering mapping yet.

### Build146 Increment18 — P0 connected browser negotiation and route ownership
- B02/B03/B05: same-device browser sound now opens the browser handshake listener before constructing the CarWithin source. A real WebSocket `ready` message with audio-clock capability is required, not merely a listening port or video request. Freeze one effective `audioEnabled` value before provider creation; its existing DNS-SD, /info and SETUP paths use that snapshot. No-viewer timeout (8 seconds) starts video-only; browser URL is visible before the first frame. The preflight listener is the only pre-registration resource; Core retains unconditional shutdown ownership, and the browser is not started twice.
- B04/K06: last capable viewer disconnect or late capable viewer join causes a generation-checked, 3-second debounced request for fresh CarPlay negotiation, not mutation of live RTSP capability. Existing foreground-only automatic restart budget (two, shared with performance recovery) applies; foreground rechecks current readiness. Reconnect tears down video temporarily; background, exhausted budget, and forced instrument exceptions remain limits. Browser offer and actual PCM subscription remain separate. New Chinese/English player offer messages retire scheduled samples when withdrawn. Real iOS peer re-negotiation NOT RUN.
- C03/C05: selected paired Ninebot vehicle UUID now has an isolated `ninebot:` preference namespace; imported preset and ThinkerRide IDs retain precedence. Other targets without stable identity still use global settings; no IP/name inference. Special instrument exceptions retained.
- D/E/F/K: full media teardown cannot deactivate AVAudioSession unless projection actually activated it (or owns the legacy override). Browser-only, suppressed and failed-activation streams no longer release an unowned system session. Delayed auxiliary teardown retires projection HFP ownership after successful deactivation. Actual owner code tested with recording AVAudioSession double; no hardware claim.
- O: actual extracted host preflight and browser readiness lifecycle tests (capable viewer, raw/unsupported viewer, timeout, multiple viewers, late join, last disconnect, debounce, retired generation), actual session owner tests, bilingual JS withdrawal/PCM fidelity and existing regression checks. Provider and public API unchanged. Apple Full, real device routes, all-mode readiness and no-sound acceptance NOT RUN. Existing upstream exact-deliver comparison fails identically on Increment17; not weakened. Browser external-picture fixture timed out, not a pass. See delivery evidence for exact results.

### Build146 Increment19 — P0 admission, route output and restart isolation
- B01/B02/M01–M04: sink admission now follows the actual selected output. `.phone` is a valid native/system-selected sink for all external projection output modes; `.browser` requires the implemented browser output and a configured port; `.carWithin` remains limited to remote-receiver mode; documented forced-instrument exceptions remain unchanged. This corrects the previous host policy that rejected normal CarLife/E-link/instrument phone-output sessions even when global/device preferences were enabled. Browser mode with `.browser` still requires a capable WebSocket handshake before provider construction.
- B04/K06: browser capability renegotiation now has an independent four-restart budget per manual projection, separate from the two performance restarts. Background changes coalesce to the latest readiness reason and are applied after returning to foreground. This prevents picture-quality restarts from consuming the ability to add/withdraw audio capability; the budget remains bounded against unstable viewers.
- C05/C06/D01: reviewed the blanket `.carAudio` suppression as a likely cause of route-picker bounce/silence because it returns before shared AVAudioSession activation. An attempted provider-source removal was reverted: the active CarWithin provider lock/workflow requires a reviewed provider revision, which is not available in this environment. The guard therefore remains in the final source and C06 remains unresolved. Existing SETUP routing keeps browser and native playback mutually exclusive and private streams local; this does not prove device-level loopback is absent.
- O: 13 F04 aggregate gates pass, including 120 selected-sink and 720 end-to-end mode/sink/preference combinations, 2,304 privacy/route decisions, browser readiness negotiation, independent audio restart budget, HFP/session ownership, browser PCM precision, media preflight, privacy and exact upstream media delivery with the single intentional F04 `refreshAudioDemand()` hook. `test_browser_external_picture.py` passes standalone (26 s). Changed Swift files pass `swiftc -parse`.
- Environment: Linux x86_64 / Swift 6.2.1; no `xcodebuild`, Apple SDK compile, binary ABI validation, iPhone, browser LAN receiver or physical vehicle. Apple Full, device acceptance, control-center route stability, CarAudio loopback, and all-mode connected-sink acceptance remain open.

### Build146 Increment20 — core route, connected declaration and duplex retirement
- P0 C06/D01: reviewed and changed local Provider `CarPlayAudio.swift`: remove blanket CarAudio suppression before/after activation, preserve authenticated decode, exclusive native/browser sink, private audio, interruption denial and generation checks. No speaker override. Local-integrated provider revision checkpoint20 and exact byte lock recorded; upstream gate unchanged. See F04-PROVIDER-REVIEW-INCREMENT20.md. Physical feedback loop and route-picker acceptance NOT RUN.
- B02/B04/M02/M03: local browser with phone output now requires actual WebSocket video-ready handshake (not browser audio capability); browser PCM still requires audio-capable handshake. CarLife readiness requires live control/video links, established protocol authentication and first video request; pause does not withdraw. Automotive EasyConn readiness comes from actual negotiated/transmitting PXC state, not configured address. All three freeze audioEnabled before source construction; preflight output is not restarted on source registration. Timeout 8 s -> video-only; stable change 3 s -> fresh negotiation, bounded by the existing four-restart audio budget. No live RTSP mutation. Other instruments, AirPlay and CarLink remain preflight-intent only; legacy EasyConn needs first source video and is not moved into preflight. Device-level connection/restart behavior NOT RUN.
- E/F/K: native media-services reset retires graph and private capture; no automatic mic restart. After successful full session retirement, a projection-created duplex category returns to playback on the next playback-only activation; host-owned duplex/HFP retained. Foreground rechecks actual readiness instead of replaying stale deferred restart reason.
- C: existing preset/BLE/Ninebot identities retained. No new verified stable device identity for unbound CarLife/EasyConn or browser clients before negotiation; do not infer identity from IP/name/network. Per-device coverage remains partial.
- O: added CarLife/EasyConn host negotiation fixture, extended browser native handshake and actual shared session owner fixtures; aggregate now includes browser negotiation, external negotiation and session ownership. Existing input retirement and coarse source fixtures updated for the actual extracted helper. Apple Full, ABI, IPA, actual iPhone/car/browser LAN, all-mode lifecycle and high-spec audio acceptance remain open. See delivery logs for exact results. Revised 110-task numbering remains unmapped to original 54-task checkpoint; no fabricated completion rate.
- Source provenance: historical `--require-reviewed` gate fails on Increment19 (11 pending file decisions, 80 stale Swift links, 2 ambiguous declarations). Increment20 initially invalidated 2 more historical decisions and 9 links through the PXC readiness snapshot; reviewed the exact changed file and rebound only the 15 previously reviewed anchors and 3 existing adapted decisions across the pinned batches. Historical counts restored to baseline; gate still fails, not waived. See evidence. Candidate acceptance routing remains blocked by this pre-existing provenance backlog. The interrupted aggregate run and all independent gate results are retained.

### Build146 Fix1 deployment recovery
CI 50441298677 (edf4cc1) F04 Apple 19/19, product protection 5/5; IPA blocked by historical provenance and output retirement. ff0333b updates the CarLife generation-bound resource fixture; Fix1 revalidates historical source map and ledger against exact current source (13 pending, 80 stale, 2 ambiguous -> zero). See BUILD146-FIX1-PROVENANCE.md and delivery evidence. No audio runtime changes relative to deployed Increment20. Apple CI and device matrix remain pending on Fix1; user deploys the candidate, no remote push here.
Fix1 explicit pinned 2b17cab candidate review also revalidated 10 pending dispositions, 37 stale anchors and one ambiguous initializer to zero; both historical and candidate strict gates are retained. See BUILD146-FIX1-CANDIDATE-REVIEW.md.

### Build146 Fix2 — owner-directed single audio switch
Supersedes Increment18–20 connection-readiness declaration and per-device override policy. Existing SoundSettingsStore `carPlayAudioChannelEnabled` (default true, persisted UserDefaults) is the sole host declaration input for every configuration. No instrument override, mode/sink/port/device predicate, preflight wait or readiness-triggered source restart. Existing browser packet subscription and actual transport lifecycle remain independent. Old device preference dictionary is not erased but no longer consulted. Changes apply on next connection; outgoing iPad uses the remote receiver's actual declaration, not a local override. Existing provider and ABI unchanged. Replaced obsolete readiness-negotiation assertions with user-switch persistence and no-restart checks; preserved transport readiness and resource retirement tests. Apple Full and real vehicle audio remain required; no claim of actual sound restoration.

### Build146 Fix3 — instrument audio defaults
Owner clarification: preserve the switch on two-wheel/instrument modes and restore CarWithin 2b17cab initial states. The original upstream predicate enables NS125LA, RT150E, UFR150VVL and legacy EasyConn PXC instruments; other instruments default off. Automotive EasyConn remains an ordinary mode. Explicit user changes are persisted per output mode (not per physical vehicle); ordinary modes retain the existing global switch. No automatic connection/route detection or renegotiation. Five targeted local regressions, Swift parse, provider lock and both strict provenance checks passed; Apple Full and device audio remain unverified. See delivery Evidence for exact commit/tree and results.

### Build146 Fix4 — native render recovery (candidate)
- P0: native queue now accounts for `.dataRendered` rather than device playback completion. Soft 750ms backlog recovery stops only the player, clears queued frames and reanchors RTP feedback, invalidates callbacks, retains decoder/engine/session; one-second recovery cooldown, existing two-second hard admission bound. Recovery deliberately drops stale audio, not lossless playback. Device timing/underrun behavior requires Apple/device validation.
- P0: native decoded aggregate peak/non-silent/invalid counts and render progress (no audio samples or device IDs stored), reported even when native admission fails after decoding. Render callback is not proof of audible output.
- P0: synchronous retirement request rejects queued packets and pending main-thread microphone starts before queued teardown; in-flight operations still finish on their owning queue.
- P0 car speaker silence, same-device loopback, auxiliary keepalive conflict and route freedom remain open; no physical/virtual classification or forced routing. Fix3 switch/defaults unchanged. Browser/private routing unchanged. P1/P2 remain as previously tracked; no new format capability advertised.
- Portable F04 16/16, additional output retirement, Swift parse, provider lock and both strict provenance checks pass. Initial candidate audit detected stale anchors after provider edit; 12 exact declaration references rebound using unchanged diff lines; final stale=0. Apple Full/IPA/device and Windows execution unavailable. No remote push.

### Build146 Fix4 base — experimental EasyConn PXC Wi-Fi music
- With CarPlay audio enabled on the experimental EasyConn modes using OpenCfMoto, offer decoded stream 102 as PCM16. Start independently of 0x10020 flags, require an explicit 0x20091 reply before sending 0x60000030, and bound pending PCM and writes by the live socket/session. Existing capability reporting remains diagnostic.
- Static observations of the reference binary support the command IDs, the six start fields and raw 20 ms PCM chunks. The cache-time offer, receiver response variants, socket choice and device playback require device verification. Ford plain and instrument-specific transport variants are outside this candidate.

### Build146 Fix4 — EasyConn 6.7 compatibility candidate
- Base commit `b3d0adc7a23e448d87bc04709c6b1588edd63785`, with the previous experimental PXC audio candidate applied. No version increment.
- Match EasyConn 6.7's four-field music start request and associate the acknowledgment with the originating socket and echoed header token. Report system-key packets from the mirror control channel for device verification.
- Confirm the live receiver's control-channel selection, then verify the start, matched acknowledgment, first PCM write and audible output. Check next/previous key logs on the target head unit before mapping them to CarPlay input. Apple build and device gates are pending.

### Build146 Fix4 — CarLife PCM and CarLink AAC candidate
- Merged CarLife media/navigation PCM into the EasyConn 6.7 candidate. Browser forwarding is disabled for the protocol output modes.
- Direct and relay CarLink paths forward authenticated AAC-LC access units from stream 102 before decoding. The pinned CarLink muxer requires 48 kHz stereo, advertised only for this CarLink music stream. An incompatible stream stays on the existing local route with a diagnostic. Private audio stays local.
- Build the current native provider and CarLink library together. The macOS/iOS and receiver playback gates remain open.

### Build146 Fix4 — EasyConn 6.7 and 7.0.1 compatibility candidate
- The standard and Pgyer 7.0.1 APKs have identical ECSDK native libraries across every included ABI. Reuse the PXC video, negotiated touch and PCM protocols. Android hardware-to-app event delivery still depends on the head unit.
- Route supported mirror system keys and PXC 0x10350 button events through the active CarPlay input. Reject stale output generations. After a music offer times out or is rejected, try the other selected channel on the same peer once, using a new token. Send PCM only on the acknowledged connection.
- Strict source audits, provider lock, project wiring and static audio admission checks passed. Swift tests, iOS build and device playback/input remain pending.

### Build146 Fix4 — CarLink duplex voice and EasyConn navigation candidate
- CarLink direct and compatible relay receive navigation/Siri as PCM voice and calls as PCM telephony. A negotiated CarPlay microphone port requests the CarLink mono PCM input in 20 ms frames. Return to the source's negotiated PCM/Opus profile. The dedicated vehicle callback is independent of browser audio and is scoped to the active media and output.
- EasyConn uses the SDK's separate TTS start/data/stop flow for navigation, independently of music. Short prompts queue within a bounded window before their own acknowledged token. The SDK's talkie role does not establish a CarPlay telephony route. EasyConn call playback and microphone routing are open pending a verified vehicle telephony trace or SDK interface.
- Both static audio route checks, upstream review and exact source locks were checked. Swift/Rust/Xcode build, iPhone/receiver playback, navigation focus and two-way voice acceptance have not run.

### Build146 Fix4 — vehicle audio Apple CI recovery
- Apple Silicon Full run 50486140967 failed on candidate 827fdc2. CarLife now assigns the UUID to each Session, including the retirement fixture. The shared standalone PXC test driver compiles the production command catalogue.
- Apple CI rerun and vehicle acceptance remain pending.

### Build146 Fix4 — vehicle audio Full CI follow-up
- Run 50487915705 passed source review, product protection, and absent/bundled/prebuilt Apple builds. IPA delivery was skipped because standalone regression and the provider revision cycle failed.
- Both standalone PXC fixtures now build against the real OpenCfMotoKit Swift package. The browser PCM regression verifies the browser and vehicle voice paths independently. The provider cycle permits the two reviewed shared source transitions by exact old/new hashes, while preserving the historical/current/rollback binary checks.
- Local Python checks, static PCM route and provider cycle fixtures passed. Apple Full rerun and vehicle acceptance remain pending.

### Build146 Fix4 — standalone PXC fixture dependency repair
- Run 50490114192 passed bundled/absent/prebuilt, the provider revision cycle, source and product review, and the standalone F04 audio gate. Both standalone PXC transport fixtures failed because importing the full SDK also activated the app-only bridge.
- Restore the standalone fixtures' native socket path. The optional OpenCfMotoCore capability diagnostic uses the same availability guard as the existing bridge; iOS behavior is unchanged. The fixtures compile the actual source without rewriting it.
- A new Apple Full run is required for IPA delivery.

### Build146 Fix4 — CarLife and EasyConn PCM continuity
- Apple Full #50495558865 passed on e44e356. The user confirmed music and navigation output for CarLife and EasyConn, with audible stutter.
- CarLife logs per-stream decoded input, TCP completions, dispatch wait, gaps and drop reasons. Navigation has a separate dispatch reservation. CarLife and EasyConn share a PCM16 packer that directly copies contiguous integer samples on little-endian iOS and retains the negotiated sample rate and channel count.
- EasyConn logs per-role PCM input, TCP writes, gaps, pending frames and drop reasons. The music backlog limit is 120 ms instead of 60 ms to cover brief write stalls. No audio codec or wire-format changes.
- Target vehicle continuity and Apple Full rerun remain pending.

### Build146 Fix4 — per-protocol audio channel mapping
- CarLife also routes explicitly typed CarPlay main-stream alerts and navigation to the TTS socket, without touching the media socket. Alternate audio already uses TTS. Telephony and Siri continue through the system route.
- EasyConn uses separate PXC music and TTS sessions; telephony and Siri remain on iOS routing. CarLink keeps media AAC, prompt/Siri voice PCM and telephony voice PCM with negotiated vehicle microphone input.
- Shared prompt channels carry the categories the target receiver exposes. Verify music continuity, navigation and alert interruption, call/Siri microphone and per-category volume on the actual receiver.

### Build146 Fix4 — target CarLife VR diagnostics
- Confirmed the uploaded 4.0.M2.4 vehicle APK records 16 kHz mono PCM16 and uses a CarLife VR upstream data message.
- Log authenticated VR control metadata and the first VR frame size per observed capture; log the readiness of TCP channel 9242. Do not log or forward microphone samples. Keep the iOS system route for Siri and HFP calls.
- Active CarLife VR capture and dynamic handoff still require matching the actual start/stop handshake. EasyConn Siri remains gated by evidence of the target PXC VR and CarMic session.

### Build146 Fix4 — CarLife navigation prompt retirement
- Based on the cp2cl session behavior, close the CarLife TTS player after 700 ms without successfully queued navigation PCM. Keep the media channel active and announce TTS format again for the next prompt.
- Keep timer work bounded to one scheduled check per CarLife session. A later prompt moves the deadline; protocol/session teardown remains authoritative.
- CarLife VR still requires a target-specific active capture and fallback trial. Bluetooth HFP remains the call path.

### Build146 Fix4 — CarLife Siri VR candidate
- Admit CarLife Siri voice only when the authenticated VR socket is ready. Start car microphone recording only after a CarPlay microphone request, use the cp2cl VR and command-module state sequence, and stop recording and playback on retirement.
- Repacketize the vehicle's mono 16 kHz PCM into the negotiated CarPlay microphone format. A missing first microphone frame retires VR and disables it for subsequent Siri requests in that CarLife session; the current request must be retried.
- CarLife telephony stays on iOS/Bluetooth HFP. Apple Full and the target 4.0.M2.4 Siri audio/recording/lifecycle test remain pending.
