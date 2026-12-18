# 测试与验收

## 当前证据与边界

Build142 Fix2 `588bd1ee` 的 Apple Silicon full Run #50070175650 成功：四模式、产品保护、独立 Provider 周期、Siri、Ninebot、KCP 和 IPA 均通过。生产 ABI audit 有 14 条 warning（10 条 evolution、其余 4 条），SDK/NativeBoundary 缺 public interface 证据；历史 SDK 试验 binary hashes 相同。Build143 开启 epoch 1 生产配置并强化证据，SDK 不同源码/二进制同 Linux 工具链 4/4 通过。本候选 Apple 未执行，不能沿用 Build142 结论。两 Runner、设备、性能、跨工具链及 legacy ABI 均须另行验收。

## 接管新增 F04 门禁

bash Tools/test_f04_regressions.sh OUTPUT_DIR [--apple] 独立运行宿主接线、音频生命周期、PiP、浏览器、车把、协议 /info 测试；Apple 模式额外执行实际 iPhoneOS 跨模块编译、macOS codec 与媒体 SETUP 验证。独立记录 exit code，任何失败不放行。不代替四模式、生产 ABI 或设备实测。详见 [设备验收表](F04-DEVICE-ACCEPTANCE.md)。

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

历史警告 22 条：8 SDK evolution、2 NativeBoundary evolution、1 MainActor、6 KCP、2 音频旧 API、2 AppIntents、1 未修改变量。Build142 Fix2 已获 Apple full；生产仍有 10 条 ABI 与 4 条其他 warning。Build143 加入生产 epoch 门禁，实际 warning 数量须由新 CI 确认。不追求隐藏告警。每次 Apple build 收集真实 warning count、分类、文件、工具链、变化与原因；不得把历史数量作为当前结果。

发布前全部当前有效任务验收，或经明确范围处置；full CI 双 runner、签名安装及真实设备、性能、独立更新和兼容验证独立记录。不再要求旧版产品回滚包。验证脚本中的兼容/失败隔离门禁保持不变，不能借取消归档要求放宽测试。

## Build143 ABI epoch 验收

详见 `docs/architecture/BUILD143-ABI-EPOCH.md`。旧 Build142 通过证据单独标注为迁移基线；本候选的 Apple CI、IPA、Windows 实际运行均不得标成通过。源码构建使用现行配置，`audit_native_abi.py --require-epoch` 对最终 full/quick 实际产物的三模块 public interface、编译调用、ABI descriptors 和 evolution/未知枚举诊断失败关闭。Apple 专项保留 SDK direct warnings-as-errors 和三模块 API/ABI descriptors；Provider 新 epoch 替换周期保留原不变消费者及失败隔离。不同 SDK source / binary hash 是四组合试验的硬条件。Linux synthetic fixture 只测试门禁行为，不是 Apple 产物证据。
