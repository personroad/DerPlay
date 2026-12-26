# DerPlay

0.9.9 Build009：取消逐次114额外关键帧请求及亿连音乐固定起播等待，合并浏览器首次能力报告；仍待真机验收。

DerPlay 为应用主体，CarPlay、CarLink、CarLife、EasyConn 是四个同级协议模块。CarPlay 的连接、认证、会话、音视频及传输源码直接编译进本地 App，不再使用旧独立提供者 ABI。车型参数统一归入 VehicleProfiles。

`App/Info.plist` 的内部构建号为 9，界面与 IPA 文件名显示 Build009；后续依次增加。GitHub Release 标签为 `v0.9.9-build9`。

使用 Xcode 构建 DerPlay scheme，或通过 GitHub Actions 的 DerPlay Build 工作流选择 Intel / Apple Silicon。CarLink Rust 本地源码构建为可选路径，见 Tools/build_carlink_direct.sh。

本次将已确认的 PXC 画布与默认参数分开，将当前有效协商反馈到原生规划；未知 FPS 不冒充设备上限。已有兼容边界、媒体机制及真实设备验收仍需继续处理。保留全部必要许可证和来源记录。

Build003：区分无限制与未报告FPS，转发车机RESET至原生关键帧恢复，保留媒体包头时间戳。运行中原生帧率调整和源时间戳仍待验证，不虚报成功，不自建时钟。
