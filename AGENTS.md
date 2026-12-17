# DerPlay AI 开发接管入口（现行）

**当前产品基线：0.0.1 Build142；运行时源码基线 e8f94baccbec93e0842d103db98ff85591153f23。** 交付清单的 commit/tree 是包含当前文档的实际接管提交。无当前 Build142 Apple CI/签名 IPA/实车证据。不要将旧 CI 当当前验收。所有者确认 CarWithin 与 DerPlay 同属本人、不同 GitHub 账号；工程及许可边界仍保持。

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

先取得 Build142 完整 Apple CI 与实际 ABI trial，核查历史 22 条警告的真实变化。生产 SDK/NativeBoundary evolution 未启用，不能直接切换；先完成 ABI epoch 与独立消费者验证，再实施最小改动。Siri/MainActor、KCP、变量第一轮本地通过，Apple/真实 BLE/仪表待验收。音频旧 API、AppIntents、内存/线程/生命周期和预编译产物复用待处理；cache 接入已做、实际命中率未证明。原有功能保持。功能开发待底层验收后按 P0/P2 推进。

每次交付更新 TASKS 状态、实际 commit/tree、实施内容、测试命令/结果、失败与阻塞、下一步。只保存当前有效证据，单 ZIP；文档变更不冒充新产品 Build。新 AI 不需要旧版本归档即可从这里开始。
