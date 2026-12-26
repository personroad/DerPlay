# DerPlay 多品牌 BMS：来源与验收边界

适用于 0.9.9-Build196 的源码说明，不是硬件支持或实车验收声明。

当前 `Sources/TDSCarKitCore/BMSFamily.swift` 将达锂 / 百衡及天邦达标记为实验保护板，并要求试连。`BMSTrialBoards.swift` 包含 D2 / 81 / A5 和 83 / 84 的读取解析；`BMSReadOnlyProtocol.swift` 定义只读会话，不提供参数写入、校准或 MOS 控制接口。设备凭据由 `Modules/DerPlayBMSCredentials` 的 `BMSAccessStore` 按设备 UUID 存入本机 Keychain。

协议来源：

- 达锂、天邦达报文布局参考 [Fancy / NinebotDash](https://github.com/zyfzsi/NinebotDash/tree/ba7f7807cfdd567a7b4df039a5990f0abe5a02f4) 与 [patman15 / aiobmsble](https://github.com/patman15/aiobmsble/tree/76da1674a496600f388567d8779ea3ae949bef79)，对应 `BMSTrialBoards.swift` 的来源注释。
- 多品牌 Swift 协议参考 [lswlc33/maibms](https://github.com/lswlc33/maibms/tree/6bbb5d64ef823385df5f5b8dd54580594a604ba5)，保留 `LICENSES/maibms-MIT.txt` 与 `App/maibms-MIT.txt`。
- 上游完整说明保存在固定 CarWithin 快照中。上游实物反馈、显示修复及测试结果不作为 DerPlay 的验收证据。

`bash Tools/test_bms.sh` 是本地协议测试入口。模拟报文测试不替代设备读数、电流方向、重连、长期刷新及显示链路的实际验证。
