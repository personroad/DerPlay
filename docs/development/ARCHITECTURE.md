# DerPlay 现行架构与模块设计

基于当前源码 Build142；以下为职责图，不是全部链接依赖。机器可执行的真相是 `Architecture/ownership.json`、`Engines/CarWithin/EngineSources.json`、`Engines/CarWithin/Version.lock.json`、各 `Package.swift`、`Tools/native_link_membership.py` 与生成工程。

```mermaid
flowchart TD
  UI[Application: Views / ViewModels / Coordinators] --> HOST[AppHost / Adapters]
  HOST --> CORE[DerPlayCore: session, resource, routing]
  CORE --> SDK[IntegrationContracts SDK]
  HOST --> SDK
  SDK -. provider contracts .-> CW[CarWithinNativeUnit]
  SDK -. capability contracts .-> CAP[Vehicle outputs / BLE BMS / other capabilities]
  CW --> N[NativeBoundary / shared transport & crypto]
  HOST --> N
```

## 模块职责与开发定位

| 路径 | 责任与边界 |
|---|---|
| `App/DerPlay/Views`, `Models`, `ViewModels`, `Coordinators`, `Services` | 独立 UI、设置、布局、主页及全屏呈现；不直接持有全局协议资源。 |
| `App/DerPlay/Adapters`, `App/NativeReceiver.swift`, `App/ReceiverConfiguration.swift`, `App/ReceiverViewController.swift` | 具体 AppHost 装配、权限、配置及平台接线；不建立第二全局控制中心。 |
| `Modules/DerPlayCore` | `DerPlayRuntime`, `SessionManager`, `ProviderRegistry`, `ProjectionSourceLease`, `OutputLifecycle`, `VideoOutputFlow`, `AudioRouter`, `VehicleDataHub` 等，负责全局会话、准入、资源调度、媒体/输入、设备数据及恢复。 |
| `Modules/DerPlayIntegrationContracts` | `ProviderContracts`, `ProjectionContracts`, `ProjectionRuntimePorts`, `ProjectionInputContracts`, `ProjectionOutputFlow`, `ProjectionAudioPolicy` 等；最小公开能力/生命周期/数据/媒体契约，不依赖产品 UI 或具体引擎。 |
| `Engines/CarWithin/Source` | CarWithin 具体控制、认证、局部会话、网络及音视频；保留成熟协议实现，不依赖 Core 或产品 UI。 |
| `Engines/CarWithin/Adapter` | DerPlay 所有的宿主工厂、入口及信息适配；上游更新不能覆盖。 |
| `Sources/TDSCarKitCore`, `Sources/CTDSCarKitCrypto`, `Native/CarWithinSharedCrypto`, `Native/FrameworkHeaders`, `Native/CarWithinSharedImports.swift` | 共享协议、加密和原生构建边界；`DerPlayNativeBoundary` 的实际成员以生成器与 native graph 为准。 |
| `Modules/DerPlayCarWithinTransport`, `DerPlayReceiverSupport`, `DerPlayBLETransport`, `DerPlayBMSCredentials` | 既有传输、接收辅助、BLE、凭据边界；禁止为拆包重复资源。 |
| `Modules/DerPlayAutomotiveEasyConn`, `DerPlayVehicleProfiles`, `DerPlayNinebotProtocol`, `DerPlayKoveProtocol`, `DerPlayKoveTransport`; `Vendor/OpenCfMotoKit` | 粗粒度输出策略与车型、协议模块；具体 socket/状态机仍部分在宿主，不能虚称全部迁移。 |
| `App/PxcConnection.swift`, `App/OpenCfMotoPxcBridge.swift`, `App/CarLinkDirect.swift`, `App/CarLinkRelay.swift`, `Native/CarLinkDirect`, `App/VideoOutputServer.swift`, `App/BrowserReceiverPage.swift` | 现有汽车亿连、PXC、CarLink、浏览器输出及传输接线；保留不同协议的真实行为。 |
| `App/ProjectionAudioSession.swift`, `App/HandlebarBluetoothControl.swift`, `App/ANTBMSClient.swift`, `App/ANTBMSController.swift`, `App/BMS*` | Apple 平台音频端口、车把/Siri、BMS 读取及产品展示；具体所有权依机器清单。 |
| `ProjectionWidget`, `App/Info.plist`, `TDSCarKit.xcodeproj`, `Tools/generate_project.py` | App/Widget 产品标识、权限、平台与版本；生成器控制工程。 |
| `Upstream`, `Architecture`, `Tools`, `.github/workflows` | 固定来源、所有权、测试、构建及 CI；不属于运行时 UI。 |

## 关键数据流与不变量

启动：AppHost 解析已有配置与能力 → Core 准入会话、资源和代际 → Adapter 创建真实 provider → 引擎进行具体协议连接。媒体：引擎真实帧/PTS → SDK 端口 → Core 当前路由及流控 → 本机或输出模块；触控走当前会话、区域和坐标映射回协议，禁止伪造帧或时间戳。音频：平台会话租约与 provider 流控协调，保留路由和隐私约束。停止：先退休当前 generation/route，再取消回调、停止资源、释放租约；部分启动失败也清理。BMS：独立 BLE 生命周期、真实采样与凭据；经数据 hub/适配给产品展示，不造数据、不建立第二全局 store。全局状态唯一，局部状态机属于能力模块。

## ABI 与模块装配

CarWithinNativeUnit 已开启 library evolution；生产 SDK/NativeBoundary 尚未迁移。Build142 的 SDK 隔离试验用同一 Linux 工具链、相同源码的 resilient 构建，交叉链接四组成功，不证明历史 iOS ABI 或跨工具链兼容。Apple CI #50048384670 的实际 iPhoneOS Xcode build 已为三个模块生成并验证 public interface，但旧收集器漏查 SwiftPM 的 `Intermediates.noindex`，导致证据收集失败；修复实现见 `Tools/test_apple_abi_evolution_trial.py`。新 trial 从 Xcode verification log 定位接口、直接以 `-warnings-as-errors` 编译 SDK，并生成三个模块的 iPhoneOS API/ABI descriptors。`ProjectionControlCommand` 消费端对未知未来枚举值安全忽略，见 `docs/architecture/BUILD142-ABI-FORWARD-COMPAT.md`。生产 SDK/NativeBoundary 配置仍不切换，直到新 Apple trial 与独立消费者验证通过。完整 CI 还包含真实 provider 替换兼容试验和 bundled/absent/prebuilt/standalone；保持门禁，先定义 ABI epoch、API/ABI 描述、导出符号、所有权和独立消费测试，不能仅改 build flag 或取消旧试验。源兼容与二进制兼容分别标记。用户取消旧 DerPlay 产品回滚交付，不取消独立引擎失败隔离/替换兼容性的工程验证；现有内部 fixture 是测试输入。

## 修改规则与待解决风险

不为拆包、数量或统一样式重写成熟实现；不加无收益高频转发、队列、缓冲、编解码或复制。改动 shared boundary 先核实所有权、线程/队列、生命周期、协议以及 SourceMap/IntegrationLedger 哈希。当前首要风险：SDK/NativeBoundary evolution、音频旧 API、跨工具链、资源泄漏、独立 prebuilt 安全复用、真实性能与 Apple/实车验证。具体状态由任务台账记录，不声称全架构已完成。
