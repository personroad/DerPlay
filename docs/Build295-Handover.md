# Build295 接手说明（当前有效，优先于历史记录）

## 1. 基线、范围与工作规则
- 本版 0.9.9 Build295 基于 Build294 `db7dd557638f216bbc22caa18a5d999ac32ac873`，一次性固化此前九轮累计补丁 `DerPlay-Build294-pending-control-stall-video-scheduling.patch`（48文件、+1981/-170；不含本次版本/交接文档）。前八个补丁均已包含，**不要重复叠加**。
- 原始逐轮源码审计、实现及当时测试记录见 `docs/Build294-Pending-Capability-Stage1-3.md`（第一至第九轮；前段的未完成描述由后段最新状态覆盖）。本说明不将历史源码阶段成果等同真机验收；原38项正式任务及所有原始编号见交付根目录 TASK-REGISTER.md、TASKS.md、STABILITY-CLEAN-REGISTER.md。
- 用户要求：连续开发累计源码；只有明确要求才升版本/打包；不自行推送远程；不附原始编译、设备或测试日志；不删除正式CI门禁，不提前销项。每次先查真实源码和测试，披露退出码、失败、超时、平台限制；不靠模拟或诊断日志冒充真机闭环。禁止猜测协议字段或回退整个项目来掩盖问题。
- 保护 CarLink 原有业务、九号/台铃/极核/春风等专用两轮车固定协议、BMS 原生数据、Build018 系统音频回退、本机原生音频固定关闭。共用接收层修改必须回归这些范围。已取消：人为最低帧率、未经证明的动态 FPS/码率/画质、用114拉帧反控原生产帧、虚拟麦克风/主动录音替代系统语音、通用CarLife HEVC、通用亿连HEVC/AAC专项、原生圆角实验及BMS视频合成/悬浮窗。勿重新引入。

## 2. 本次已固化的九轮修改（源码阶段）
| 轮次 | 主要成果 | 仍需确认 |
|---|---|---|
| 1 | 浏览器 HEVC 三态、H264/HEVC独立判断、同模式同网络临时报告隔离 | 真实硬件解码及刷新率不能由浏览器探测完全证明 |
| 2 | 最终 `/info` 与成功 SETUP 的同控制会话证据对照 | 声明不等于接收/接受，不强制拒绝 |
| 3 | ScreenStream 每条记录独立编码，SETUP 安装时绑定声明快照，复用参数集尺寸解析 | 真实 AEAD 跨编码、Apple CoreMedia、物理画面待验 |
| 4 | 浏览器监听器优先预协商、报告或8秒回退只提交一次，原连接保留；PCM提交格式证据；浏览器有效画面触控 | 无客户端回退、迟到报告与真实网页/车机待验；AAC标签非独立识别 |
| 5 | CarLife INIT越界与触点释放；通用亿连 RLY17当前画布首次成功写入后触控、归一化坐标；无效PCM准入前过滤 | 写入完成不是车机显示；真实方向、Safe Area、物理黑边待验 |
| 6 | CarLife AAC延后ADTS封装、空队列定时器精简；亿连ACK及导航STOP竞争保护 | 真实音频节拍、播放连续性及背压根因待验 |
| 7 | 独立 ReceiverAudioSetupLifetime；CarLife普通PCM/AAC；亿连100/102共用通道代际 | 合并缓冲任一成员退休可能丢弃其他成员有效尾包，需验 |
| 8 | 通话/Siri/导航独立来源、媒体准入与STOP分离；退休主动清理；麦克风回调失效保护 | 已交TCP/远端命令不可撤销，真实通话、Siri及导航待验 |
| 9 | 通用亿连控制连接整帧写入超时恢复，默认8秒阈值+5秒检查，FIFO不提前释放；CarLife视频末帧工作器退休 | 慢但有进展也可能关闭，单连接重建及媒体通道超时待验；未拆共用串行队列 |

关键位置：`App/DerPlay/UI/ReceiverViewController.swift`（启动、模式配置、自由画布）、`App/DerPlay/Outputs/Browser/{BrowserReceiverPage,VideoOutputServer}.swift` 与 `App/Localization/Receiver.en.html`（两语言页面内部版本1.0.21）；`App/Protocols/CarPlay/{Capabilities/CarPlayInfo,Session/CarPlayControlSession,Media/CarPlayMediaSession,Media/CarPlayAudio,Receiver/NativeReceiver}.swift`；`Sources/DerPlayProtocolCore/ScreenStream.swift`；`App/DerPlay/Adapters/ReceiverProjectionSource.swift`；`App/Protocols/CarLife/CarLifeOutput.swift`；`App/Protocols/EasyConn/{EasyConnPxcBridge,EasyConnVideoOutput,PxcConnection}.swift` 与 `Core/Sources/DerPlayEasyConnCore/Link/` 下 LinkSession/LinkOptions/EasyConnLink/DashProbeClient；`Modules/DerPlayIntegrationContracts/.../ProjectionAudioPolicy.swift`。新增定向测试 `Tools/test_browser_initial_preflight.py`、`Tools/test_scoped_audio_setup.py` 已接入既有 Full 测试脚本。详见九轮记录和实际 diff。

## 3. 用户最新优先级（接手后继续，不要重复开发已实施部分）
1. 通用亿连视频媒体通道长时间写入阻塞及完整恢复：先验证真实字节进展与整帧耗时差别、FIFO/部分帧/连接身份、114拉帧与GOP、关闭后重连；禁止重发半帧、绕锁或影响专用车型。现有超时仅控制连接。EC-R08/10/12–15、RELAY-12、NEXT-03/04、FIX/STAB相关。
2. CarLife 音视频共用执行队列加密、封包、回调依赖：审计共享状态及所有权，证明执行竞争，再精简；保持独立TCP、顺序、音频采样节拍和控制消息，不能贸然拆队列。CL11–14/16、AUDIO-R11/12、NEXT-02、STAB/CLEAN。
3. 全模式自由画布及原生画面旋转：本机/浏览器/亿连目前自动或只读，CarLife自动/横/竖可编辑；iPad原方向控制保留。各模式原生方向、尺寸、Safe Area/View Area、实际呈现及HID统一；不要直接交换专用仪表固定宽高或增加转码。CAP-R11–15、CL09/10、EC画布专项、INPUT-R04/05、PENDING-03/04。
4. 原生音视频时间戳及输出时序：分别建立同会话、同SETUP、实际传输格式/PTS与实际呈现的证据；保持RTP32位回绕和采样节拍，未知保持未知，不能将本机发包时间假作车机播放时间。AUDIO-R04/05/08/09/11、CL11–14、EC-R15、RELAY-11。
5. 重复NAL解析、PCM复制、非必要缓存/等待：基于生产源码、性能数据和字节/时序等价测试；保留协议所需封装、端序、FIFO、关键帧/GOP恢复和必要转换。RELAY、CLEAN。不得凭源码减少推断功耗改善。
6. 全模式设备能力→传递→声明→SETUP→实际输出的五阶段仍未最终闭环。真实设备来源/能力/用户配置/协议限制/未知分开；通用四模式逐项验收，保护专用模式。不要仅增加独立日志或把本地提交当远端接受。

## 4. 同时保留的历史未完成事项（不等于本轮计划全部启动）
- CAP-R01–16、AUDIO-R01–16、CL01–18、EC-R01–16、RELAY-01–15、INPUT-R01–08、NEXT-01–10、FIX-01–20、STAB-01–57、CLEAN-01–62、CI-R01–12、AUDIT-285-01–05/AUDIT-286-01 原编号均保留；已取消/冻结项按原记录处理，不把重叠专项简单求和。原始表格以根目录台账为准。
- 运行中切换互联模式的设置即时同步和待刷新/实际运行作用域隔离；收藏及Wi-Fi草稿/Keychain异常回滚；BMS实时活动（未开始）；首页信息去重（待确定）；桌面备用图标仅讨论；OEM灰底完整PNG的深色/透明适配尚待真机。Build294 UI任务见 `docs/Build294-Tasks.md`，保留互联K、车辆A、HD；汽车/两轮车历史灰底OEM `prerendered=true`，旧透明遮罩保留；新默认标清、编码/FPS/Dock/比例自动，显式保存值保留，本机原生音频关闭。
- CLEAN-61 NativeReceiver非Sendable警告、CLEAN-62废弃音频路由API；AUDIT启动延迟、主线程预览积压、玻璃菜单、全屏安全区/旋转、封面拒绝/生成关联；NEXT-09 Windows下载EOF；CI-R真实耗时与缓存命中率，保持Full门禁；PERF-02/RELAY-15/NEXT-10真机延迟、CPU、内存、功耗、发热、长时间稳定性。历史7.1秒异常断连根因未证实。用户此前反映编译太长，不能因此降低门禁。

## 5. 验收和回归边界
本次只把实际累计补丁固化并递增版本、补交接文档，不另开新功能。此前每轮实际报告及未完成测试在九轮记录中保存；历史报告不是本次重新执行的结果。本次重新执行的结果见 `docs/Build295-Verification.md`。Apple SDK 正式类型检查、Apple Silicon Full、加密跨编码 XCTest、真实 CoreMedia 尺寸、亿连阻塞写入退休 Core 集成、H264 像素对照、真实车机显示/音频/通话/触控及性能仍未取得本版通过证据。用户未提供 Build294 最终编译结果，不能断言成功。无正式IPA，无远程推送。先解决编译失败再开发，不用猜测替换 SDK API。

## 6. 接手/恢复步骤
交付 ZIP 解压后先读根 `START-HERE.md`、`AI-CONTINUE.md`（当前顶部），核对 `SHA256SUMS.txt`、`Windows/deployment-manifest.json`。使用 `git clone -b build295 Git/derplay.bundle DerPlay`，`git -C DerPlay fsck --full --strict`，确认提交与 manifest，进入源码目录 `sha256sum -c ../SOURCE-SHA256.txt`。Windows 使用 `DerPlay-OneClick.cmd` 菜单4校验、5恢复、7 Apple Silicon Full、3查询/下载。不要把历史路径当当前文件，也不要将 Git Bundle 当作增量补丁；包含完整可恢复源码和Git历史。旧补丁仅作为差异审计，不能在 build295 再应用。新AI先阅读本说明、九轮记录、原任务台账，然后报告实际恢复的 HEAD、待办与当前测试状态；不需要用户重新口述历史。
