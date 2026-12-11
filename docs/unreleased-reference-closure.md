# Build47 未发布参考功能闭合

基线：3f0764942bf7b543bd7d44e00cb33c752930e70d。用户已验证参考项目可用；本工作区不是正式 Build48 或 IPA。

- EC03/EC12：按 DashCast.Ford InstrumentDiscovery 多候选方式，Ford 路径收集同网段 Bonjour IPv4/实际系统网关，手动地址限定同一主机；独立候选地址与真实邀请端口接入 PxcConnection，失败先释放旧监听再试下一候选。保留显式认证方式，绝不自动降级。原有仪表路径不改变。测试使用实际 PxcConnection 与 POSIX socket：第一端口失败，第二非默认端口握手、协商、拉帧；Bonjour 和 CfmotoOutput worker 完整运行仍待 Apple/实车。
- EC12：参考 DashCastAppIntents/DashCastAutomation，复用现有 scene/receiver、独立测试图案入口。增加当前视频源及汽车连接状态查询（不启动 App），前台测试连接/停止；状态来自媒体协商和实际 TCP 发送，不证明车机显示。无后台冷启动承诺。Apple SDK 未有，AppIntents 未完整编译。
- EC13：修复同 IP/相同设置不同协商画布或端口的历史记录覆盖；独立保存绑定快照、兼容 v1 绑定，避免 12 条历史淘汰删除车辆绑定。显式恢复已保存邀请端口。旧记录若此前已丢失无法恢复。Swift 存储回归通过。
- 上游设置字面 208 无缺项，根路由 8/8；严格审计保留原有扩展差异报警（64/68 档、10/12 构建方法与原版一致），不能声称完全通过。原版移植、设置融合、身份及全 App Swift 语法解析通过。TCP 15 个场景（含新候选案例；Linux 同网段 fixture，非真实车机）。全量 Core/BMS 未重跑；之前 CommonCrypto 阻塞。
- 原生音频/麦克风、USB、未知协议自动识别、主动及后台唤醒、剩余按键扩展不属于参考 iOS 无线基本能力，仍登记待证据。Ford/AA-Bridge 蓝牙音频保持。Headlink 音频文档缺数据。真实上游 Git 访问 DNS 失败；Apple SDK、签名、Windows、车辆实际验收缺环境。不得宣称正式销项。

原始参考 ZIP 保留用户提供原件；不复制认证材料。保持 0.0.1 Build47、唯一 CarWithin 核心及汽车扩展 opt-in；未推送/合并/发布。
