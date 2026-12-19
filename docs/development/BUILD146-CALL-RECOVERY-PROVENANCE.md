# Build146 通话保活修复溯源重绑定

本记录只重绑定历史 CarWithin 集成决策的当前目标文件哈希，不改变既有 `adapted` 处置，也不声明上游实现与 DerPlay 具备语义等价性。

Build146 通话保活修复修改了以下 DerPlay 目标文件：

- `Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/CarWithinControlListener.swift`
- `App/OpenCfMotoPxcBridge.swift`
- `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/LinkTypes.swift`
- `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/LinkSession.swift`

CarLife 监听器的 `DefunctConnection` 处理保留已认证控制会话并异步重启监听器。EasyConn 的临时 TCP 错误进入已有重连路径。历史映射、上游快照、协议声明和原有适配决策均保持不变。Apple 编译与车辆互操作性由独立验收流程负责。
