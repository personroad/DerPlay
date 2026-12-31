# Build261 — Build260 Xcode 编译修复

- FIX-260-01：实际 Run 52846799904（8ab7fd8）Xcode exit 65，ReceiverViewController.swift:314 的 VehiclePresetStore.Entry 无 displayName；使用既有 entry.preset.displayName，不改车辆数据或协议。
- FIX-260-02：将真实 pendingOutputTitle 属性及真实 VehiclePresetStore.Entry / VehiclePreset 类型编入 Swift 5 定向夹具；六条路径及旧错误负对照；接入原有 Mac 预检 swift-semantics，保留所有原门禁。
- FIX-260-03：递增版本、Git 增量提交、固定 SHA256 清单及菜单4/5。保留原38项、CONN-REFRESH-01～16、UI-70～89及历史任务，CAP-DYN保持取消。
- 原始日志显示 Ubuntu 预检、Rust 编译通过，Xcode 374.06 秒后 exit 65；后续完整门禁与IPA未生成。此次本地定向验证非完整 Apple SDK 编译，仍需 GitHub 实际编译及真机验收。
