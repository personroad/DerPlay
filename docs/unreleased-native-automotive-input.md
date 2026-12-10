# Build48 后默认输入与触点能力统一（未发布）

用户授权取消亿连触控、按键开关，取消亿连独立触点数量限制，并核查公共输入上限。基线 `2b7f7c76b6585cf1b48af4ff1d66b85bbb2a39b9`，正式 Build48 不变。

- EC09/EC10：删除 UIKit 两个开关及配置、运行期 gating；已识别触控及按键在原会话/视频门禁内直接转发。旧偏好清除；保留旧记录字段仅供解码与迁移，记录身份不再区分退休开关。标准 PXC/Ford 握手和认证边界保持不变；未证实按键不映射，Ford 普通业务按键与媒体 HOME/BACK 沿用已证实路径。原车型及上游设置不动。
- EC09：业务通道解析不再拒绝非零触点编号（来自 Ford 参考帧的 slot 字段，真实汽车多指业务帧仍待验收）；PXC 转发和 TouchTracker 不再以 2 限制触点数。保留帧类型、按键字段、触点状态、坐标边界、会话归属和资源释放检查。所有有效源触点传入 NativeReceiver 公共入口。公共 CarPlayInfo.touchContacts=2 和描述符未改动；不声称支持三指以上的 CarPlay 执行。
- T05：多源公共 TouchSlots 原有同一报告释放与复用同一 slot 的缺陷，导致 touchReport 取首条时可能漏掉抬起。现在仅在同一更新发生复用时先报告旧触点释放，再报告新触点按下；正常事件仍发一份报告。该修复共用于所有互联模式，不增加新核心或设置。
- EC13：旧开关值不再恢复；保持握手、画布、码率、IP/端口、Wi-Fi 绑定快照；旧键兼容，等价记录合并，不将开关状态作为车辆身份。

## 能力依据和未完成事项

Apple WWDC25 `https://developer.apple.com/videos/play/wwdc2025/216/` 公开确认支持多点触控的车机在 iOS 26 导航应用可处理缩放、旋转、倾斜等双指手势；`https://developer.apple.com/carplay/` 亦确认多点触控能力，但没有给出可据以更改 CarPlay HID 公共最大触点数的数字。CarbitLink 公开产品 `https://easyconn.net/product` 未公开触点上限。用户提供的 Headlink `docs/protocol/input.md` 记录协议 slot、车机 touchMode 和真实第二触点；DashCast.Ford `App/EasyConnWire.swift` 读取 slot 并在参考实现中仅处理 slot 0。上述依据不能证明亿连官方/Apple 最大触点数；其他设备的通用 USB/HID 或 Android 多点能力不等于 CarPlay 验证。当前保留 CarWithin 原始两个公共触点，待可靠规范或真实设备证据后统一提升，不以猜测更改描述符。

本地 TCP 验证业务非零 slot、媒体第三 slot、默认已知按键转发及释放；纯 Swift tracker 超过两个触点，公共 slot 释放先于复用，旧存储与绑定兼容。相关日志在 `Test-Logs/unreleased-native-input/`。首次设置回归失败源于旧测试仍要求恢复已删除的偏好，保留初次日志并修正断言。Apple SDK 完整编译、真机/HID 实际执行、未证实按键/原生音频/USB 等待原台账条件；不新增任务，不销项，不推送或发布。
