# 开发、CI、同步与交付规范

## 接管与实施

1. 从交付清单的当前 commit/tree 离线恢复到新目录，确认 `git status --short` 为空。不要从旧安装包恢复。读取 `AGENTS.md`、PRODUCT、ARCHITECTURE、TASKS、VALIDATION；核查对应源码及证据。
2. 选择当前阶段未关闭任务，定义预期行为、失败案例、兼容约束。互不冲突任务可以并行，公共文件先协调；实际工具不支持后台时只交付当前真实结果。不要逐项索要确认；涉及外部授权或不可逆远端变更须明确授权。
3. 改动最小化，先复现/加回归、实现、独立测试、集中门禁；不隐藏警告、不删测试、不降低优化；源码与文档、任务及来源映射一同提交。版本号按实质产品改动更新；文档/包装修订不递增 Build。
4. 任何实际发布、安装、签名、远端主/稳定分支改动需单独授权。候选部署通过用户执行一键程序；普通 fast-forward、远端精确 SHA 校验、重复任务保护及安全取消保留。

## CI 运行策略

`.github/workflows/ios-build.yml`：Intel `macos-26-intel` (x86_64)、Apple Silicon `macos-26` (arm64)，用户自行选择。quick：独立 Ubuntu 回归与来源审计并行，macOS 一次 bundled Release 构建及 ABI 采集/IPA 验证；full：所有四种 native link 模式、独立 provider/SDK 与 Apple 生产配置 ABI 专项、产品保护、最终 bundled IPA。任何 full 门禁未通过不得视为完整验收。

ABI epoch 1 在正常 Apple 候选配置开启，独立 ABI 专项在 disposable clone 中使用同一已提交配置，不再临时修改 manifest；Apple 收集器必须优先读取 `SwiftVerifyEmittedModuleInterface` 日志中的确切输出路径，并同时检查 Products 与 Intermediates（SwiftPM target 通常只在 Intermediates 生成 interface）。SDK 另以相同 iPhoneOS target 直接 `swiftc -warnings-as-errors` 编译，避免 dependency warning suppression；三个模块分别生成 iPhoneOS API/ABI digester descriptors。最终 full/quick IPA 还必须通过 `audit_native_abi.py --require-epoch`，不能绕过。该证据只证明新 epoch 编译及接口门禁，不证明旧 non-resilient iOS 二进制可替换。Provider 源文件有改动时，必须同步更新 `Version.lock.json`、`Revision.json`、SourceMap target hashes 和 IntegrationLedger 对应批次；未同步的 revision 不得导出或消费。

Build142 quick 已接入 `build/compilation-cas` 原生 Xcode compilation cache 与 Actions 缓存；主机架构、OS/Xcode/Swift/SDK 指纹隔离，内容由编译器验证；不缓存旧 IPA/最终 Framework，不改 Release 优化。记录冷/热耗时、cache hit/remark、恢复与上传耗时、Xcode timing summary；`Tools/monitor_xcode_build.py` 每 30 秒记录进程、CPU、RSS、内存和磁盘。缓存实测与 prebuilt 复用、增量效果、full 消除重复构建尚待完成。复用候选必须核对源码/SDK/ABI/架构/工具链、编译参数、二进制 hash 和依赖图，校验失败重新构建而非沿用旧产物。

## 同一所有者的双仓库同步

CarWithin 由同一业主通过另一 GitHub 账号维护；不改变两个仓库的独立身份、访问权限及许可。固定参考源：`Upstream/manifest.json`、`Upstream/snapshots/`、`SourceMap.json`、`IntegrationLedger.json`、`review-evidence/`，引擎活动版本以 `Engines/CarWithin/Revision.json`、`Version.lock.json` 为准。已审查快照不等于活动完整引擎 pin。

- 拉取明确 commit 的候选，只读审查，不自动向 CarWithin 写入。比较文件和声明映射；记录 direct-sync/adapted/equivalent/deferred、理由与精确哈希，不把词法匹配当语义等价。
- 优先替换 provider-owned 源与最小 adapter 改动；不可覆盖 DerPlayCore、SDK、App/UI/设置/配置。保留原有所有权及有效设置；验证改动目标哈希，更新 ledger/SourceMap、必要证据和 engine lock。
- 隔离集成后运行来源、所有权、ABI、native link、协议/产品、实际 Apple 与设备门禁。失败候选不得激活。内部替换/失败隔离机制与测试仍用于可靠更新，不建立或分发旧产品回滚版本。

## 交付约定

单 ZIP：当前源码 bundle、精简部署清单、校验清单、Windows 启动脚本、当前开发文档及必要测试证据；不附旧 DerPlay IPA、日志 ZIP、原始项目归档、旧回滚标签、重复测试输出或历史交接包。源码 bundle 保留正常 Git 推送及既有 ABI fixture 所需的祖先对象，不强推、不重写远端历史；只发布当前候选 branch 引用。仓库内固定上游快照、引用的源码/审查证据和许可不得以历史包名义删除。文档入口同步写入源码，不依赖外部聊天。

交付清单固定版本、commit、tree、bundle SHA256、分支、runner、profile；校验 ZIP CRC、所有 SHA256、独立 clone、fsck、测试依赖提交可读及普通推送祖先关系。菜单 3 只匹配当前精确提交，并核验真实 Run/runner/profile 与 IPA hash；更新文档 commit 后旧 IPA 不冒充新提交。日志仅保存有诊断价值的当前证据，不保存秘密、签名材料或个人数据。Windows 实际运行与 Apple CI 必须由真实环境验证。
