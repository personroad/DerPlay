# 0.0.1 Build132 — 内部开发检查点（未发布）

- 按所有者要求，App、Widget、未签名 IPA 与内部交付编号统一为 Build132；保留历史 Build65 记录，不代表发布或 Apple/设备验收。
- 保留已融合 CarWithin Build28、独立引擎入口及完整源码回退机制，详见正式任务台账。

# 0.0.1 Build65 — 内部源码检查点（未发布）

- 本次使用既有 OpenCfMoto 桥接补齐春风四个 MotoPlay 实验档，按车型与 SSID 记忆真实协商画布、隔离显示区域记录，800NK Advanced 默认顶部 22 px；区分控制连接、提交画面和 TCP 写入状态。仪表触控与车把按键仍待实测。
- 既有固定候选 75d6b348 的其他三个实验档 NWF150、STORR500、DS625X 及 552X 2025 款 800×368 修正保留；赛600RS、368G、500SR 保活及 UFR150 VVL 逐次拉帧保留。九号恢复、极核 Bonjour/内存缓存及浏览器低拷贝保留；iOS 16 首帧诊断区分控制、验证、视频请求和关键帧等待。均按实际源码及历史台账记录，不宣称实车验证。
- 11 个现有 Package 不变，继续第三种折中架构，不重写成熟协议。完整 Apple 编译、真实设备、独立宿主和整体引擎升级回退未验收。固定上游原始发布资料在原始快照；不沿用其产品版本号或发布状态。
- [实际源码及验证](docs/architecture/UPSTREAM-MOTOPLAY-COARSE-PORT.md)。

# 0.0.1 Build64

- 输出启动注册表与停止顺序迁移至 `DerPlayReceiverSupport`：13 组启动、19 项无条件停止；App 保留具体输出对象、队列、generation 和监听器归属。
- PXC 新增关闭状态和明确引擎选择策略，保留并发关闭等待、首个错误、车型端口及认证行为；尚未完成完整会话引擎拆包。
- 浏览器视频、汽车亿连/OpenCfMoto 触控接入 IntegrationContracts；HID 像素换算复用画布契约；缺失源 PTS 表示为 nil，不伪造时间戳。
- 建立运行时依赖清单及 CI 接线检查，三方审查仍只读，保留固定上游证据。
- 本地验证：27 项 Swift 模块测试、16 个 PXC TCP 场景、353 项策略/解析检查、64 项车型路由、90 帧 H.264 解码像素哈希一致，工程及源码检查通过。
- 尚无 Apple Xcode/iOS SDK、IPA、真机和 UxPlay 验收；这是开发候选，不是正式发布版本。

# 0.0.1 Build63

- **真实模块迁移 A：** 新建 `Modules/DerPlayVehicleProfiles` Swift Package，将四个 DerPlay 自有 EasyConn 档位（`easyConnGeneric`、`easyConnGenericLegacy`、`easyConnGenericAuto`、`automotiveEasyConn`）的展示元数据、画布尺寸、FPS 和 PXC 策略从 `MotorcycleProfile` 的分支逻辑迁移到独立目录；`MotorcycleProfile` 保留为兼容门面，稳定 raw ID、菜单顺序和 PXC 配置值不变。
- 将 `EasyConnGenericCanvas` 和按 SSID 保存的画布记忆逻辑迁移到 `DerPlayVehicleProfiles`，保持旧 UserDefaults 键、七种画布 raw value、尺寸和验证边界。
- **真实模块迁移 B：** 新建 `Modules/DerPlayReceiverSupport`，将 `ReconnectingInstrument`、不可变回连探针和“回连后是否仍无新视频”的纯策略从 `NativeReceiver` 拆出；`NativeReceiver` 仍负责队列调度、网络地址检查、关键帧请求和 UI 回调。
- **真实模块迁移 C：** 将 Ford 普通握手专用的服务名匹配、CLIENT_INFO、普通采集包校验、辅助业务应答、按键诊断及认证失败策略从通用 `AutomotiveEasyConnAdapter` 移至 `FordPlainProtocol`；`PxcConnection`、`EasyConnDiscovery` 和 `CfmotoOutput` 改为直接调用该协议边界。没有增加从安全/认证 PXC 自动降级到 Ford 明文模式的行为。
- Xcode 工程生成器链接新的 VehicleProfiles 和 ReceiverSupport 本地 Package；架构 CI 对四个 DerPlay 包执行测试，并扫描所有 DerPlay Package 的所有权边界。
- 保留 CarWithin 命名车型的既有行为、PXC/iAP2/MFi/RTSP 会话、OpenCfMoto 通用 PXC、H.264、HID/触控、CarLife、CarLink、浏览器及系统屏幕镜像行为。
- **本次是三个有实际源码差异的模块化切片，不代表 CarWithin 核心已完整独立成包。** `NativeReceiver` 的输出启动分支、`PxcConnection` 的完整状态机、命名车型定义和 `ReceiverViewController` 仍留在 App 目标中，列为下一阶段任务。
- 本地验证：四个 Swift Package 共 21 项单元测试通过；EasyConn/车型配置 353 项纯逻辑及解析检查通过；CarPlay TCP fixture 16 个场景通过；FFmpeg 15 帧解码像素哈希一致；工程接线、屏幕镜像、Bonjour/本地网络、共享监听器、上游快照及源码所有权检查通过。
- Linux 环境缺少 Apple `Darwin`、`CoreGraphics` 和 Xcode/iOS SDK；未完成 Xcode iOS 目标编译、IPA、iPhone 安装、真实仪表及 UxPlay 验收。

# 0.0.1 Build62

- **真实模块迁移：** 将 DerPlay 自有的 `AutomotiveEasyConnAdapter.swift` 从 App 源码目录迁移到独立 Swift Package `Modules/DerPlayAutomotiveEasyConn`；旧路径文件已删除，不是复制一份后继续双重维护。
- 将 iOS App 的汽车亿连调用点改为导入独立模块；Xcode 工程生成器增加本地 Package 产品依赖。
- 保留汽车亿连适配器原有公开行为、偏好设置键、服务名匹配、触控解析、画布约束、网络绑定和连接记录语义；不改 OpenCfMoto PXC 握手、CarPlay 接收生命周期或 HID 会话。
- 增加 6 项独立模块测试，并把包测试、源码所有权检查和工程接线检查加入架构 CI。
- 更新原有 smoke harness 的源码路径；通用 EasyConn 路由、OpenCfMoto 路由、FFmpeg H.264 像素一致性和项目接线检查通过。
- 本次完成的是第一块真实 Integration 代码迁移；`NativeReceiver`、`PxcConnection`、`MotorcycleProfile`、`ReceiverViewController` 等共享边界仍未完成拆分。
- 当前环境未提供 Apple Xcode/iOS SDK，尚未生成 IPA 或完成 iPhone/车机真机验收。

# 0.0.1 Build60

- 基于 Build59 合并 CarWithin 上游 75d6b34 的经过审查的低风险修复；不执行 82 个提交的整体合并。
- 移植 Annex-B NAL 范围解析与一次性缓冲封装，减少每帧拆分、重组时的大量 Data 复制。
- 移植 WebSocket 帧头独立编码及边界测试，浏览器媒体帧改为合并头部和载荷后发送；保留 DerPlay 浏览器播放统计功能。
- 移植 PXC 连接关闭串行化：并发关闭必须等待旧监听 socket 释放后才允许下一会话继续绑定端口。
- 保留 Build59 的 _airplay._tcp Bonjour 声明和 NoAuth 诊断；仍需用户在 iPhone 本地网络设置中允许 DerPlay。
- 未整体移植与 DerPlay 冲突的 NativeReceiver、PxcConnection、ReceiverViewController、Info.plist、车型配置及工程文件；不改 iAP2/MFi/RTSP 握手。
- 新增上游移植回归检查及 Annex-B/WebSocket 边界单元测试。
- 已完成源码级测试；仍需 GitHub Actions 的 Xcode 真机目标编译及 iPhone/车机实测。

# 0.0.1 Build59

- 修复 Build58 中所有 CarPlay 模式启动时的 Bonjour 授权失败：`NativeReceiver` 通过 `NWListener.Service` 发布 `_airplay._tcp`，但 App `Info.plist` 的 `NSBonjourServices` 漏掉了该服务类型，真机因此返回 `NWError -65555 NoAuth`，监听器随后失败并停止整个接收会话。
- 在 `NSBonjourServices` 中补齐 `_airplay._tcp`，保留 `_tds-carkit._tcp`、`_carplay-ctrl._tcp` 和 `_EasyConn._tcp`；保留已有 `NSLocalNetworkUsageDescription`。
- 为 `NoAuth` 增加明确的诊断提示，指导检查 Bonjour 声明及 iPhone「设置 → 隐私与安全性 → 本地网络」中的 DerPlay 授权。
- 增加自动回归测试，扫描 App 源码使用的 Bonjour 服务类型，确保每一种都声明在 `NSBonjourServices` 中，并加入 GitHub Actions 必需检查。
- 本次只修复网络服务声明和错误诊断，不改 iAP2/MFi、RTSP、H.264、CarLife、亿连 PXC/OpenCfMoto、触控或视频输出协议。
- 静态与源码检查通过不等于真机已验收；仍需 GitHub Actions 编译并在 iPhone 上确认本地网络权限已允许、各模式成功启动。

# 0.0.1 Build58

- 恢复 DerPlay 独立的 AirPlay 视频投送模式，同时保留 Build57 的 iPhone 系统屏幕镜像 Scene 修复；两种输出由用户分别选择，不再互相替代。
- 互联模式重新提供「AirPlay」选项；只有明确选择该模式并启动 CarPlay 时，才为当前会话创建独立 HLS 地址、启动 AVPlayer，并显示视频优先的 `AVRoutePickerView`。
- 修正 AirPlay 路由控件：使用 iOS 支持的 `AVRoutePickerView`，不访问 macOS 专属的 `player` 属性；显式关闭 AVPlayer 因外接屏幕出现而自动切换外部播放，避免无意抢占控制中心屏幕镜像。用户仍可在 DerPlay AirPlay 输出设置中主动选择媒体接收设备。
- 保留 AppDelegate/SceneDelegate 对非交互式外接显示 Scene 的拒绝逻辑；不为系统屏幕镜像创建 DerPlay 自有外接窗口。
- 说明：`NativeReceiver` 运行时发布的 `_airplay._tcp` 是 iPhone 连接 DerPlay CarPlay 接收端所需的输入服务，不是 DerPlay 的 HLS 视频发送广播；本轮保留该 CarPlay 输入服务。
- 保留亿连 PXC/OpenCfMoto、Browser、CarLife、CarLink、车型配置、触控和本机视频显示。HLS 仍为实验性、视频-only 输出；UxPlay/智能电视兼容性和真机 AirPlay 仍待验收。
- 本候选完成静态回归、HLS/fMP4 smoke 和 Swift 语法解析；未在当前环境执行 Apple Xcode/iOS SDK 编译、IPA 或 iPhone/UxPlay 真机测试。

# 0.0.1 Build57

- 修复 iPhone 系统屏幕镜像被 DerPlay 外接显示场景替换的问题：`AppDelegate` 仅为 `.windowApplication` 配置 `SceneDelegate`；对系统提供的非交互式外接显示场景返回无 delegate 的配置，`SceneDelegate` 再做一次角色校验，不创建第二个 `UIWindow`。
- 这对应 iOS 16–26 的 UIScene 外接显示行为：如果普通应用把自己的窗口附加到 `windowExternalDisplayNonInteractive` 场景，系统会停止镜像主屏幕，外部屏幕改为显示单独的应用窗口。DerPlay 现在让 iOS 继续镜像 iPhone 主窗口。
- 暂停 DerPlay 自己的实验性 AirPlay HLS 视频发送入口：从互联模式菜单移除、旧设置迁移到浏览器输出。更正：`NativeReceiver` 仍发布 `_airplay._tcp` 作为 iPhone 发现 DerPlay CarPlay 接收端的输入服务；它不是 app-level HLS 视频发送广播。iPhone 控制中心的系统「屏幕镜像」仍由 iOS 管理。
- 保留 CarPlay、亿连 PXC、浏览器输出、CarLife、CarLink、车型适配、触控和本机视频渲染逻辑；不改其连接协议。
- 静态回归覆盖外接显示 Scene 拒绝、app-level HLS 输出模式迁移和视频层延迟创建。尚未完成 Apple Xcode 编译、iPhone 安装及 UxPlay 真机验收。

# 0.0.1 Build56

- 延迟创建本机 `AVSampleBufferDisplayLayer`：打开 DerPlay 和浏览主界面时不再预先分配/挂载硬件视频显示层；只有收到 CarPlay 视频参数集、真正准备本机视频显示时才创建。
- 停止 CarPlay 并重置本机视频会话时，移除显示层、停止媒体请求、清空显示图像并解除通知观察；下一次会话按需重新创建。
- 增加 AirPlay 屏幕镜像诊断：记录 `UIScreen.isCaptured` 变化、App/Scene 生命周期、音频会话类别/模式/选项、当前输出路由及显示层是否存在。
- 不改 CarPlay iAP2/MFi/RTSP/H.264 协议、浏览器流、AirPlay HLS 封装或触控坐标逻辑。
- 本候选的目标是验证“打开 DerPlay 即导致 UxPlay 镜像冻结”是否与空闲硬件视频显示层有关；静态回归通过不等于已证明真机根因，仍需在 iPhone + UxPlay 上测试。

# 0.0.1 Build55

- 修复 AirPlay 输出路由选择器未绑定到 DerPlay 的 AVPlayer 的问题：现在 `AVRoutePickerView.player` 明确指向当前 HLS 播放器，避免只切换应用级音频路由而没有路由视频播放器。
- 停止 AirPlay 输出时解除播放器绑定，避免旧会话残留。
- 将 AirPlay 播放器状态（AVPlayerItem 状态、播放时间状态、外部视频状态、音频路由和错误）保留到 Release 日志。
- 将 AirPlay HLS HTTP 请求日志保留到 Release，便于确认接收端是否真正请求播放列表、初始化段和视频分段。
- 本轮属于 AirPlay 路由接线与诊断修复；尚未完成 Apple Xcode 编译、UxPlay/电视互操作及真机验收。

# 0.0.1 Build54

- 对齐 OpenCfMoto 的 DashMemory 思路：通用 PXC 在连接时按 Wi-Fi SSID 记住实际协商画布；默认「自动匹配上次仪表画布」，下次启动 CarPlay 时使用该尺寸和横竖比例。
- 对齐 OpenCfMoto 的画布坐标语义：PXC 触控先按当前视频的居中等比视口反算，再转换为 CarPlay HID 坐标；黑边区域不作为触控目标。
- 保留 OpenCfMoto 原有 PXC 握手、身份认证、触控帧解析和 GhostTouchFilter，不改已正常工作的连接及媒体协议。
- 增加竖屏画布学习、SSID 隔离和 1072×2336 画布下触控视口映射测试。
- 本次完成源码与可运行的纯逻辑/协议回归测试；仍需 Xcode 真机编译，并在仪表上复测首次学习后的第二次启动、画面方向及触控位置。

# 0.0.1 Build53

- 修复通用亿连 OpenCfMoto PXC 连接在视频画布协商后立即失败的问题：之前把 2160 像素高度限制错误地用于竖屏画布。
- 统一使用亿连输出的单边尺寸与总像素预算校验，允许日志中实际协商的 1072×2336 画布（单边不超过 4096、总像素不超过 3840×2160）。
- 增加 1072×2336、4096×2024 竖向/超长画布测试；超出单边或总像素预算仍会安全拒绝。
- 不修改 CarWithin 现有命名车型、R518、BMS、音频核心及其他互联模式。
- 本次完成源码和模拟/静态测试；尚未完成 Apple Xcode 编译及真实车机复测。

# 0.0.1 Build52

- Fix the single generic EasyConn entry to use OpenCfMoto PXC discovery, automatic device-profile selection, session, media pull and touch path.
- Remove the active Ford-specific default, handshake selector and candidate scan from the user flow; a gateway address is no longer treated as a verified dashboard.
- Use the same OpenCfMoto Bonjour discovery for manual search; leave the address blank for full automatic discovery.
- Keep existing named vehicle profiles on their original CarWithin implementation.
- Align generic EasyConn source canvas to PXC 16-pixel capture dimensions and allow negotiated wide displays up to 3840×2160.
- Keep H.264 direct relay gated by Baseline/profile/canvas/FPS/bitrate/queue compatibility; fall back to the existing transcode path when needed.
- No Apple Xcode build, IPA, or physical dashboard acceptance is claimed.

# 版本更新记录（Changelog）

[English](CHANGELOG.en.md) · **简体中文** · [返回项目首页](README.md)

完整安装包、校验文件与各版详细发布附件请见 [GitHub Releases](https://github.com/xmz28/CarWithin/releases)。

## DerPlay 0.0.1 Build51 候选（未签名、待实车验收）

- 通用 OpenCfMoto 亿连优先尝试 H.264 原码流直通；仅在 Baseline、协商画布、实测帧率和码率均兼容时启用，不兼容或持续积压时自动回退原有 CarWithin 转码路径。
- 直通路径保留原始图像 NAL，仅在 IDR 前补齐 SPS/PPS；使用有界 GOP 队列，避免丢弃依赖帧造成花屏。
- 仅影响通用亿连 PXC／自动识别／通用 Legacy 档。所有已命名车型的既有 CarWithin 输出实现保持不变。
- 本机显示、浏览器、AirPlay、CarLife、CarLink 已使用原始压缩视频或系统原生播放链路；本轮不重复建设媒体管线。AirPlay 的 HLS 仅作 AVPlayer 输入封装，不重新编码视频；音频仍按当前实现走 iPhone／蓝牙。
- 增加通用亿连 H.264 直通 FFmpeg 烟测：90 帧解码像素哈希一致，并验证画布不匹配和持续队列溢出会拒绝直通；增加现有本机、浏览器、AirPlay、CarLife、CarLink 输出的无转码审计。
- 本候选尚未完成 Apple Xcode/iOS 编译、签名、iPhone 安装和真实仪表验收，不代表已发布或可直接安装。

## DerPlay 0.0.1 Build50 候选（未签名、待实车验收）

- 通用 PXC、自动识别与 Legacy 档统一通过 vendored OpenCfMotoCore 建立会话；CarWithin 原有车型专用协议继续独立保留。
- 接入 OpenCfMoto Bonjour `_EasyConn._tcp` 发现，并补充真实 Wi-Fi 网关读取、同网段探测与备用端口扫描；手动填写目标 IP 时严格限制到该 IP。
- 恢复 OpenCfMoto 的可恢复失败重试和连接重建；不再将 `forceNonTouch` 作为自动档默认值。
- 增加 OpenCfMoto 仪表触控到 CarPlay HID 的多触点、坐标归一化和断线释放桥接。
- 本候选仅包含上述 PXC 接入与必要版本元数据；尚未完成 Apple Xcode 编译、签名、iPhone 安装和真实车机验收，不代表已发布或可直接安装。

## 1.1.2 更新

- 新增五羊本田 NWT150 Pro（2025 款）7 寸仪表实验档。
- 修复五羊本田 NWG150 循环重连，改善无极 250RR 的拉帧积压与花屏问题，并调整春风 800MT-X 竖屏布局。
- 新增调试模式，可查看、导出和清理诊断日志。修复艳阳 BMS 辅助读取超时后主数据停更。

## 1.1.1 更新

- **车型预设导入与更新**：可在「设置 → 车型预设」从本地 `.cwprofile` 文件、GitHub 链接或二维码添加车型，支持单档与分组菜单、左滑删除及 GitHub Release 自动检查更新。
- **声明式协议预设**：扩展可导入协议引擎，支持声明 TCP／UDP 控制握手、心跳、长度帧应答、UDP 视频分片（H.264／JPEG）及独立的 CarPlay 源画布。详见[车型预设包规范](docs/vehicle-presets.md)。
- 已在九号 5 寸仪表上验证声明式协议预设实车出画；长时间运行、断线回连及其他车型与尺寸仍待测试。

## 1.1.0 更新

- 快捷指令可直接启动或停止 CarPlay，修复关闭画中画后的残影。
- 新增春风 800MT-X、无极 250RR 和 CarLink 直连实验档，扩展仪表自动启动。
- 改善 CarPlay 启动和 ANT 重连，并缩小安装包。

## 1.0.11 更新

- 新增台铃 7 寸与升仕 150D 实验档，以及极核 AE3／AE3i 5 寸实验档。
- 修正极核 AE5i Pro 和贝纳利 552X 24 款通用档的初始画布。
- 改善九号 5／7 寸回连、首驱断线处理，以及春风和极核 6.2 寸回连超时后的自动启动。
- 新安装默认关闭灵动岛与实时活动，已保存的设置继续生效。

开发者可查看 [源码构建与 MFi 身份](SOURCE-BUILD.md#ios)。

## 1.0.10 更新

- **新增仪表档位**：张雪 820R、极核 AE6 Pro、五羊本田 NWG150（实验）和豪爵 UFR150 VVL（实验）。后两款本轮已通过手机兼容性检查，仍待实车长测。
- **仪表回连**：改善凯越 450RR 曼岛Ⅱ H.264 档、极核 6.2 寸和春风 5／6.2 寸断线后的恢复。
- **快捷指令与实时活动**：可用快捷指令打开 App 或启停投屏。可分别选择在悬浮窗和实时活动显示电池数据。
- **车把按键**：极核 AE6 Pro 支持仪表按键透传。音量键兼容模式可用经典、Siri＋主页预设，也可自定义单击和双击映射。
- **BMS**：扫描中的设备按首次发现顺序排列。新增部分蚂蚁保护板的蓝牙通道及旧版数据帧读取。

## 1.0.9 更新

- **九号自动启动与回连**：开启「仪表自动启动」后，回到车旁，iPhone 连上仪表 Wi-Fi，打开 CarWithin 即可自动启动 CarPlay。需要蓝牙唤醒的车辆先完成配对。离车后再回来，九号 4.3／5 寸支持自动恢复投屏，已通过实车测试。4.3／5／7 寸分别保存配对记录，配对后自动选中车辆。
- **浏览器输出**：连接无响应时自动重试，回连时优先请求新画面。连续切换 Wi-Fi 后的后台恢复已验证。
- **仪表自动启动**：支持部分极核、春风、九号车型，以及台铃 4.3 寸和首驱 4.3 寸。可在「连接设置」或「诊断与实验」打开，默认关闭。
- **凯越 800X 硬汉**：新增 592×800 竖屏 H.264 预设。贡献者已用公开版复测出画。
- **首驱仪表**：调整 4.3 寸回连，5 寸提供 H.264 和 JPEG 实验档，6.2 寸按上报尺寸协商。仍待实车复测。
- 改善本机 CarPlay 首帧恢复与 ANT 实时数据重连。新版 iPhone 首帧兼容性已验证，旧 iPhone 和 ANT 实板仍待测试。

## 1.0.8 更新

- **首驱仪表**：4.3 寸静止画面会定时补帧。新增 5 寸、6.2 寸实验档，6.2 寸兼容仪表上报的 1024×512 和 1024×544。首驱持续出画仍待实车复测。
- **九号 4.3 寸**：缩短新画面等待发送的时间，已通过实车验证。
- **极核**：修复使用 AE4i Pro+ 档的部分仪表约 10 秒后断开的问题，新增 AE5i Pro 6.2 寸档位。
- **新车型**：新增本田 NS150GX（25 款）、赛科龙 RT150E，以及 Leon 提供的十个实验仪表档。凯越 450RR 曼岛Ⅱ另有独立 H.264 实验档。
- 设置里的「车辆」改为「车辆名称与按钮」，补充开发与测试贡献名单。

## 1.0.7 更新

- 修复凯越 625X 仪表投屏握手。一台实车已确认出画。
- 九号 4.3 寸支持蓝牙配对与自动唤醒。收到有效仪表心跳才发送画面，失联后自动停发。
- 新增「设置 → 画面 → CarPlay 显示区域」，可为不同输出单独设置显示边距。
- 新增本田 NS150LA、NS125LA ABS 5 寸 TFT 和张雪 500RR 25／26 款实验预设。
- BMS 卡片新增大字、拖动布局和剩余／总容量显示，新增电岭只读与小哈广播电量。
- 修复画中画关闭后有时无法重新开启的问题。

本田两项已有贡献者实车出画记录。九号长时间黑屏、张雪不同年款及新 BMS 设备仍需对应硬件复测。

## 1.0.6 更新

- 新增支持首驱 480×208 仪表投屏。
- 新增极核 AE4i Pro+ 仪表入口，改进春风尺寸协商、连接重试和编码恢复。
- 扩展可选 BMS 卡片与多品牌电池接入；新增品牌、板型仍需对应硬件验证。
- 新增其他摩托车仪表方案，改善连接诊断。

首驱成功反馈仅覆盖本次测试仪表；其他型号、固件、锁屏和长期运行仍需分别验证。

## 1.0.5 更新

- 新增极核 SE+ 5/5.5 寸、AE2 Pro 5 寸和春风 5/6.2 寸适配入口，调整仪表菜单顺序。
- 新增可选的蚂蚁 ANT BMS 实时读取与电池卡片，默认关闭。
- App 和浏览器接收页支持中英文；部分新增适配提示仍使用中文。
- 改进 Wi-Fi 密码保存、CarLife 发现及 AirPlay 连接恢复，完善赞赏支持和贡献者名单。
- 设置增加「反馈与建议」，位于「诊断与实验」下、「关于」上。

维护者已验证已有功能的兼容性。新增极核、春风及 ANT BMS 尚缺少维护者对应硬件实测，不把编译或模拟协议测试当作所有型号均已兼容。
