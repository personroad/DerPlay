# 测试与验收

## 当前证据与边界

Build142 runtime source 基线 `e8f94baccbec93e0842d103db98ff85591153f23`，本轮文档/交付精简不改变运行时代码或版本。上一轮本地证据为 Core 73/73、SDK 7/7、PXC 22/22、BMS provider fixture、KCP Clang narrowing/UBSan wrap/RTT/retransmit/ACK、Siri 实际方法严格并发/生命周期、ABI audit/observability、四组 resilient SDK client/library、来源/图/路由/模拟打包通过。完整原始 Apple CI、Windows、实际签名/实车均未证明当前 Build142。生产 ABI 不切换，音频 API 与 AppIntents 警告待处理。上一轮证据与本次重打包检查分开记录；历史 CI 不能作为当前提交通过证明。

## 可执行门禁

| 类别 | 入口 | 通过条件 |
|---|---|---|
| 来源和所有权 | `Tools/verify_upstream_snapshots.py`, `carwithin_source_unit.py --verify-lock`, `upstream_provenance.py --require-reviewed`, `verify_architecture_ownership.py`, `verify_derplay_core_boundary.py` | 固定快照/锁一致，两批严格审查无待决或失效映射；无越界。候选 2b17cab 额外 `--require-resolved-declarations`，以 workflow 的完整命令为准。 |
| 可移植回归 | `bash Tools/test_quick_regressions.sh build/quick-tests` | Core/SDK/PXC/BMS/KCP/Siri/ABI audit/interface parser/forward-compatibility/observability 全通过。 |
| 路由、链接、产物 | `Tools/test_candidate_acceptance_routing.py`, `test_native_link_graph.py`, `test_native_provider_artifact.py`, `test_candidate_ipa_packaging.py` | 四模式、双 runner、quick/full、精确 SHA、防陈旧产物及候选部署保护通过。模拟不代替实际 iPhoneOS。 |
| ABI | `Tools/test_sdk_abi_baseline.py`, `test_apple_abi_evolution_trial.py`, `test_carwithin_binary_revision_cycle.py`, `audit_native_abi.py` | 接口/API/ABI 描述、实际独立消费与替换试验；明确 toolchain、ABI epoch、缺失接口；Apple 专项需要 Xcode。 |
| 产品保护 | `Tools/test_derplay_settings_fusion.sh`, `test_derplay_transplants.sh`、现有 UI/设置/媒体/协议/BMS smoke | 不破坏现有能力、配置、持久化、认证；真机 UI/实车单独验收。 |
| 真机候选 | GitHub `ios-build.yml` full；`verify_candidate_ipa_binaries.py`、`package_candidate_ipa.sh` | bundled/absent/prebuilt/standalone，独立引擎、SDK、共享边界、App、Widget，arm64 iPhoneOS，签名状态/版本/hash/Run 一致。 |
| 性能 | 原生日志/实际设备采样 | 固定手机/OS/协议/分辨率/FPS/网络/温度，冷启动及长时间场景；记录 CPU、RSS、帧率、丢帧、延迟、音画同步、功耗/热；建立实测基线后才设阈值。 |

## 设备验证脚本（人工）

停车状态下，记录 iPhone/OS、设备/车型/协议、配置、日期、Build/commit、是否冷启动、日志及现象。检查本机 CarPlay、全屏与 OEM、已有半屏/布局、接收端真实出画、触控坐标、连接/断连/重连、后台恢复、音频/电话/Siri、车把及 BMS 真实数据；九号验证丢包/重传与恢复。实验超宽屏单独记录，不扩展产品任务。不泄露凭据、身份或位置等敏感信息。每项标 PASS/FAIL/BLOCKED/NOT RUN，失败保留复现步骤，禁止将连接/编译成功视为整车支持。

## 警告及放行

历史警告 22 条：8 SDK evolution、2 NativeBoundary evolution、1 MainActor、6 KCP、2 音频旧 API、2 AppIntents、1 未修改变量。Build142 已源码整改 MainActor/KCP/变量 8 条对应问题，尚需 Apple 验证；ABI 10 条为隔离试验，4 条待兼容审查。不追求隐藏告警。每次 Apple build 收集真实 warning count、分类、文件、工具链、变化与原因；不得把历史数量作为当前结果。

发布前全部当前有效任务验收，或经明确范围处置；full CI 双 runner、签名安装及真实设备、性能、独立更新和兼容验证独立记录。不再要求旧版产品回滚包。验证脚本中的兼容/失败隔离门禁保持不变，不能借取消归档要求放宽测试。

## Build142 Apple CI #50048384670 复盘

该运行对应旧候选提交 `e8f94baccbec93e0842d103db98ff85591153f23`，不能作为本次修复提交的验收证据。源码审查、产品保护、Bundled iPhoneOS APP 构建、CarWithin 历史/当前/回退生命周期试验及 SDK API/ABI host trial 均通过；`native-provider-revision-cycle` 最后在 `test_apple_abi_evolution_trial.py` 失败，错误为缺少 `DerPlayIntegrationContracts` public interface。Xcode 实际已生成并验证 SDK interface，位置在 `Build/Intermediates.noindex/DerPlayIntegrationContracts.build/.../Objects-normal/arm64/`；旧收集器只查 `Build/Products`，所以是证据收集缺陷，不是该次 Xcode compile 失败。`standalone/absent/prebuilt` 矩阵任务被取消，IPA job 因依赖未通过而跳过。

修复后的 Apple trial：
- 从 `SwiftVerifyEmittedModuleInterface` 任务日志解析 Xcode 实际验证过的 public interface 路径，并合并 Products 与 Intermediates；排除 private/package interfaces。
- 对 SDK、NativeBoundary、CarWithinNativeUnit 分别核验真实 compiler invocation 的 `-enable-library-evolution`、interface module flags、iPhoneOS target triple。
- 对 SDK 源码再做一次独立 iPhoneOS `swiftc -warnings-as-errors` 编译，避免 SwiftPM 作为 dependency 时的 `-suppress-warnings` 掩盖 SDK 自身诊断。
- 为三个模块生成 iPhoneOS API 与 ABI digester JSON；这是新 ABI epoch 的描述证据，不是历史非 resilient 二进制兼容保证。
- `ProjectionControlCommand` 消费端新增 `@unknown default: return`，未知未来控制命令不产生任意 HID/Siri 动作；新增 portable source regression。Provider `Version.lock.json`、`Revision.json`、SourceMap 和 IntegrationLedger 已同步更新，精确哈希及审查证据随提交保存。

本地可执行 parser/forward-compatibility tests 通过后，仍必须由 Apple Silicon 或 Intel Runner 运行完整 `full` profile。生产 ABI 设置保持不变，直到真实 iPhoneOS 证据及独立消费者兼容试验完成。
