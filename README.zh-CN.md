# DerPlay

0.9.9 Build011：修复浏览器MP4旧帧率限制、未知刷新率重启退步；通用亿连增加有上游依据的空拉帧应答，待Wi-Fi实机确认。保护现有音频、触控及Build010编译体系。

DerPlay 为应用主体，CarPlay、CarLink、CarLife、EasyConn 是四个同级协议模块。CarPlay 的连接、认证、会话、音视频及传输源码直接编译进本地 App，不再使用旧独立提供者 ABI。车型参数统一归入 VehicleProfiles。

`App/Info.plist` 的内部构建号为 11，界面与 IPA 文件名显示 Build011；后续依次增加。GitHub Release 标签为 `v0.9.9-build11`。

使用 Xcode 构建 DerPlay scheme，或通过 GitHub Actions 的 DerPlay Build 工作流选择 Intel / Apple Silicon。CarLink Rust 本地源码构建为可选路径，见 Tools/build_carlink_direct.sh。

本次将已确认的 PXC 画布与默认参数分开，将当前有效协商反馈到原生规划；未知 FPS 不冒充设备上限。已有兼容边界、媒体机制及真实设备验收仍需继续处理。保留全部必要许可证和来源记录。

Build003：区分无限制与未报告FPS，转发车机RESET至原生关键帧恢复，保留媒体包头时间戳。运行中原生帧率调整和源时间戳仍待验证，不虚报成功，不自建时钟。
