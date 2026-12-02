# DerPlay 中文说明

当前项目的中文功能说明、兼容性状态、运行条件与开源许可见 [README.md](README.md)。

当前开发检查点：DerPlay 0.0.1 Build18 R388。R388 为有界全屏几何报告增加进程内记录编号和单调运行时间，保留会话归属，不记录墙上时钟或设备标识。最终分段 Python 回归覆盖200个模块、727项测试，全部通过；几何报告专项、Preflight、Swift frontend 语法解析及 Python compileall 通过。用户最近确认完成 Apple 编译和安装的版本仍为 R370；R388 尚未使用 Xcode 编译，也未在 iPhone/CarPlay 车机上验收。本轮未修改 GitHub 线上仓库。

- [源码构建](SOURCE-BUILD.md)
- [HTTPS 配置](HTTPS-SETUP.md)
- [应用内更新协议](UPDATE-PROTOCOL.md)

DerPlay 是 CarWithin 的独立衍生项目。上游历史版本及其发布包不代表 DerPlay 当前版本或验收状态。应用正式版本与构建号仅来自 `App/Info.plist`。
