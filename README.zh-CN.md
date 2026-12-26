# DerPlay

0.9.9 Build001，新架构起始版本。

DerPlay 为应用主体，CarPlay、CarLink、CarLife、EasyConn 是四个同级协议模块。CarPlay 的连接、认证、会话、音视频及传输源码直接编译进本地 App，不再使用旧独立提供者 ABI。车型参数统一归入 VehicleProfiles。

`App/Info.plist` 的内部构建号为 1，界面与 IPA 文件名显示 Build001；后续依次增加。GitHub Release 标签为 `v0.9.9-build1`。

使用 Xcode 构建 DerPlay scheme，或通过 GitHub Actions 的 DerPlay Build 工作流选择 Intel / Apple Silicon。CarLink Rust 本地源码构建为可选路径，见 Tools/build_carlink_direct.sh。

本次为有效源码集成与旧提供者退役，不宣称重新实现了全部协议。已有兼容边界、媒体机制及真实设备验收仍需继续处理。保留全部必要许可证和来源记录。
