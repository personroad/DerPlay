# DerPlay AI 开发接管入口（现行）

原接管基线为 7169f21，已继承 20831a8 完整交接，当前处于 Build145 第三次开发检查点。先读 [第三次接管增量](docs/development/F04-TAKEOVER-INCREMENT3.md)、[第二次接管增量](docs/development/F04-TAKEOVER-INCREMENT2.md)、[接管检查点](docs/development/F04-TAKEOVER-CHECKPOINT.md)、[54项专项台账](docs/development/F04-CHECKPOINT.md) 及 [真机门禁](docs/development/F04-DEVICE-ACCEPTANCE.md)。前序 Build144 接续 Build143 Intel full #50188113682。修复历史 SDK 路径及三处输出枚举警告。下文 Build143 为前序记录，双架构 full 以新提交复验。
Build143 基于已通过 Apple Silicon full 的 Build142 Fix2 `588bd1ee`（Run #50070175650，四模式、产品保护、独立 Provider 周期及未签名 IPA 通过）。当前候选启用 ABI epoch 1：SDK/NativeBoundary 生产 Library Evolution、不同源码/二进制 SDK 交叉验证、实际产物 ABI 硬门禁；历史 Provider 必须重新编译进入新 epoch，不能直接混用旧非 resilient 二进制。Build143 本地验证及真实 Apple 待验收状态见 Evidence 与 `docs/architecture/BUILD143-ABI-EPOCH.md`。 所有者确认 CarWithin 与 DerPlay 同属本人、不同 GitHub 账号；工程及许可边界仍保持。 当前开发接续 Build146 Increment11，详情见 docs/development/TASKS.md。 当前 CarWithin 集成 revision 为 `derplay-f04-audio-route-checkpoint11`；provider unit SHA256 `8f6acbc4e14f1b1e6633bf3fbc43e9e0c34cf1bada8ecf75aa3b1d43c57ba18b`，adapter unit SHA256 `c7743ed3d224dfa47f68a1b5927d7388a71e9cac5d83207f27be5d795688dd5f`。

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

优先执行 Build143 full（Apple Silicon 及 Intel）；核实新 epoch 三模块真实编译、警告、公开接口、ABI 描述、独立消费/Provider 周期、四种链接及产品保护。Linux SDK 四组合仅同工具链 common API 验证，历史非 resilient iOS 二进制、跨工具链、设备及性能仍未认证。音频旧 API、AppIntents、内存/线程/生命周期和预编译产物复用待处理；cache 接入已做、实际命中率未证明。原有功能保持。F03/F04/F05/F06 按底层验收后的既定顺序推进。

每次交付更新 TASKS 状态、实际 commit/tree、实施内容、测试命令/结果、失败与阻塞、下一步。只保存当前有效证据，单 ZIP；文档变更不冒充新产品 Build。新 AI 不需要旧版本归档即可从这里开始。


## Build146 Increment9（当前接续）

当前活动分支在 Increment8 上完成 HFP 准入所有权清理。阅读 `docs/development/F04-TAKEOVER-INCREMENT9.md`。投屏会话只移除自己先前加入的 HFP option，不清理其他宿主既有选项；A2DP 输出准入保留。已通过本地音频策略、会话/中断、能力、隐私、PiP、浏览器 PCM、车把、配置、引擎来源和 portable native-link 回归。Apple Full 与设备矩阵仍未运行。CarAudio 虚拟/物理身份不可靠、虚拟路由无声问题继续阻塞；不得将本次状态修复表述为 CarPlay 声音已恢复。

### F04 Increment12 direction
Use connection lifecycle and persisted target preferences, not physical/virtual CarAudio identity, for capability admission. Preserve instrument compatibility exceptions until validated. External startup intent is not connected readiness; do not claim dynamic declaration or route acceptance until verified.

F04 Increment13: device audio preference identity may use an explicitly selected ThinkerRide BLE peripheral UUID (namespaced), not an IP or display name. Imported preset identity retains precedence. Do not infer actual sink readiness from selection.

F04 Increment16: active provider revision `derplay-f04-audio-route-checkpoint16`, provider unit `31ce8ee0093914d42e9a45af7e350860b47c3816757ef733dfe83b45c360b283`; see TASKS for current queue bounds and privacy changes.

F04 Increment17: global preference remains independently editable for required instrument targets before connection; browser subscription epochs are per viewer and browser scheduled audio retirement is per stream. Provider revision unchanged from Increment16. See TASKS for evidence and unresolved protocol/device gates.

F04 Increment18: local browser audio requires actual capable viewer handshake before provider construction; bounded fallback and fresh foreground negotiation on stable sink changes. Actual system-session activation ownership protects unrelated routes on teardown. Ninebot paired ID added. See TASKS; Apple Full/device gates and pre-existing upstream exact-deliver comparison remain open.

F04 Increment19: phone/native output is now a valid audio sink for all external projection output modes; browser output still requires its configured port and capable WebSocket handshake. Browser capability renegotiation has a separate bounded budget from performance restarts. The `.carAudio` blanket suppression remains in provider source: an attempted removal was reverted because the active provider source-lock workflow requires a reviewed provider revision. Browser/native output remain mutually exclusive at SETUP and private audio remains local, but C06 is unresolved. Linux F04 regression suite and Swift parse pass; Apple Full and all route/loopback device acceptance remain open. See `docs/development/TASKS.md` and `docs/development/F04-AUDIO-DATA-PATH.md`.

F04 Increment20: active local-integrated provider revision `derplay-f04-audio-route-checkpoint20`, provider unit `83d8e62bb4d0ed545379da13731f298b6eddf7b41039466d23c708d21ed6637c`; see `docs/development/F04-PROVIDER-REVIEW-INCREMENT20.md`. Browser native, CarLife and automotive EasyConn preflight use live receiver readiness; `.carAudio` blanket suppression removed, no route forcing. Physical loopback, Apple Full/ABI, remaining modes and stable device identities remain open.

Build146 Fix1: deployment recovery after CI 50441298677. Historical provenance strict gate repaired by exact source/anchor review; CarLife retirement fixture generation-bound. See docs/development/BUILD146-FIX1-PROVENANCE.md and TASKS. No runtime audio changes; Apple CI and device acceptance pending.

Build146 Fix2: owner supersedes readiness-based declaration policy. All host CarPlay declarations use the existing persisted audio-channel switch alone (default on). No forced instrument or device overrides, no audio readiness waits or automatic audio renegotiation restarts. Output selection and transport lifecycle remain independent. See TASKS. Apple Full and device route acceptance pending.

Build146 Fix3: owner clarification supersedes Fix2 instrument defaults. Two-wheel/instrument switches start at original CarWithin 2b17cab declaration state, then persist explicit user changes per output mode. Ordinary modes retain Fix2 policy. See TASKS.

Build146 Fix4: local provider revision `derplay-f04-audio-route-build146-fix4`; see TASKS and F04-PROVIDER-REVIEW-FIX4.md. Native render accounting and backlog recovery, early retirement, aggregate signal evidence; Fix3 declaration policy unchanged. CarAudio silence/loopback and Apple/device gates remain open.
