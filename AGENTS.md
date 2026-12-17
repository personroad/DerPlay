# DerPlay AI 开发接管入口（现行）

**当前产品基线：0.0.1 Build142。** 上一轮 Apple CI #50048384670 对 `e8f94ba` 执行了真实 iPhoneOS 构建：源码/产品保护、Bundled 构建及历史引擎生命周期试验通过；ABI 接口收集器因只扫描 Products、漏掉 SwiftPM 的 Intermediates 接口而失败，另外三种链接模式被取消，未生成 IPA。当前接管提交包含接口收集修复、iPhoneOS API/ABI digester、SDK warnings-as-errors 试验及未来枚举值安全处理；这些新修改仍需 Apple CI 验证。无当前签名 IPA/实车证据。不要将旧 CI 当当前验收。所有者确认 CarWithin 与 DerPlay 同属本人、不同 GitHub 账号；工程及许可边界仍保持。 当前 CarWithin 集成 revision 为 `derplay-build142-abi-forward-compat`；provider unit SHA256 `b7635d4b658bb020eb800ec3912545d3ce63c223529458c7996b0e427fe4c4b8`，adapter unit SHA256 `c7743ed3d224dfa47f68a1b5927d7388a71e9cac5d83207f27be5d795688dd5f`。

## 必读顺序

1. [PRODUCT](docs/development/PRODUCT.md)：产品范围与四项功能需求。
2. [ARCHITECTURE](docs/development/ARCHITECTURE.md)：职责、真实源码定位、ABI 与运行时边界。
3. [TASKS](docs/development/TASKS.md)：唯一活动任务与执行顺序。
4. [ENGINEERING](docs/development/ENGINEERING.md)、[SOURCE-BUILD](SOURCE-BUILD.md)：开发、来源、CI、交付。
5. [VALIDATION](docs/development/VALIDATION.md)：真实证据、测试与设备门禁。先核对交付清单与当前源码，再读当前证据，不依赖聊天记忆。

## 开发授权与纪律

按任务优先级自主进行源码修改、测试、集成、文档与交付；不需逐项确认。禁止虚构成果、承诺后台工作、重复规划代替实现、无意义架构拆分、跳过门禁、隐藏警告或降低 Release 优化。不擅自推送/强推/发布/签名/安装；用户执行一键候选部署。当前只推进技术债、工程效率、运行性能与架构验收；后续仅 F03、F04、F05、F06 产品功能。F04 已恢复，A05/F02 与其他旧任务不重新激活。保护全部已有体验、设置、协议与 BMS。

最新业主范围：不保留旧 DerPlay 产品版本、IPA、回滚包、历次交付档案；当前固定参考源码、许可证、来源 hash、兼容测试 fixture 和 Git 正常推送所需祖先保留。旧仓库文档可能含过时版本/历史取消/回滚要求，仅供工程证据，不是活动指令；本文件及 `docs/development/` 优先。不得删除引用的来源证据来缩包。

## 本轮接续重点

先运行修复后的 Build142 full Apple CI：验证三模块 public `.swiftinterface` 从 Xcode verified build paths/Products/Intermediates 收集，生成 iPhoneOS API/ABI descriptors，并以 direct `swiftc -warnings-as-errors` 避免 SwiftPM dependency warning suppression。`ProjectionControlCommand` 消费端已增加 `@unknown default`，未知命令安全忽略。生产 SDK/NativeBoundary evolution 仍未启用；新试验通过也不等于历史非 resilient iOS 二进制兼容认证，必须另做独立消费者/版本迁移验证。Siri/MainActor、KCP、变量第一轮本地通过，Apple/真实 BLE/仪表待验收。音频旧 API、AppIntents、内存/线程/生命周期和预编译产物复用待处理；cache 接入已做、实际命中率未证明。原有功能保持。功能开发待底层验收后按 P0/P2 推进。

每次交付更新 TASKS 状态、实际 commit/tree、实施内容、测试命令/结果、失败与阻塞、下一步。只保存当前有效证据，单 ZIP；文档变更不冒充新产品 Build。新 AI 不需要旧版本归档即可从这里开始。
