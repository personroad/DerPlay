# Build295 — 设备能力、原生协商及媒体生命周期累计交付

基线 Build294 `db7dd55`，完整合并九轮累计补丁（48文件 +1981/-170），版本升至295。包含浏览器预协商、三态能力、/info与SETUP证据、逐记录视频编码、SPS证据、音频SETUP生命周期、CarLife/通用亿连触控与缓冲隔离、控制连接写入超时及末帧调度精简。详细任务、保护范围、未闭环事项见 `docs/Build295-Handover.md`；九轮源码记录见 `docs/Build294-Pending-Capability-Stage1-3.md`；本次复测见 `docs/Build295-Verification.md`。不提前销项，不含原始日志或正式IPA，未远程推送，Apple Full/真机仍待验证。

---

# Build293 — 修复 UIKit 富文本列表编译错误

基线 Build292 `ae7565baf0e20f49325fd40e47f08dff6812e639`。实际 Apple Silicon Full Run 53148957125 attempt2 失败。继承 attempt1 的 Ubuntu 七项预检通过，Rust/CarLink 及首页、收藏、语义等前置测试通过，正式 Xcode 26.6 (17F113)、Apple Swift 6.3.3 编译退出65（103.37秒），无 IPA。两处错误 SettingsUI.swift:865/885：UIListContentConfiguration 无 attributedSecondaryText 成员；另有 showsRouteButton 废弃警告，不属本轮修复。

修复：普通菜单继续使用原生 UIListContentConfiguration；仅已有富文本收藏和宽松使用说明条目在原生 UITableViewCell 内容区使用 UILabel.attributedText 与自适应 UIStackView，保留字号层次、颜色、行距、28pt图标、原有选择/跳转、分组表面和辅助功能。动态字体变化沿用页面 trait 重载以重建富文本。未改收藏存储/快照、主题、手势、OEM图标、媒体及协议。强化原有收藏 CI 门禁和裁切专项源码断言，禁止再次使用该不存在的成员，未删除门禁。App/Widget 版本递增293。

本地 Linux Swift 6.2.1：test_connection_profiles.py（76模式684断言及新增富文本源码断言）、test_connection_settings_layout.py（1000次事务）、test_pending289_home_crop.py（46400裁切模型）、test_home_glass_dock.py（22630布局、5042手势等）、test_derplay_build_version.py 均通过；首次并行执行外层超时未获取后两项退出码，后两项独立复测均退出0。Swift 语法解析及 git diff --check 通过。Linux 不具备 Apple UIKit SDK，未执行真实 UIKit 类型检查或渲染；Apple Full、真机以及全量CI仍待验证。版本测试合成 IPA 仅为夹具，不交付。

遵守用户无日志交付要求：不附独立编译、设备、测试原始日志或日志ZIP，保留任务与交接摘要、完整源码、Git历史、校验及Windows工具。原38项正式任务保留。运行中切换互联模式的设置项目及编辑作用域同步仍未完成，不属本轮修复。未远程推送。

---

# Build292 — Apple Full 几何夹具兼容修复及无日志交付

基线 Build291 `df87d4ad922e0d95a7b3536feae326e9bc4d2a71`。实际 Run 53147020201 attempt2，结论 failure；继承 attempt1 的 Ubuntu 七项预检通过，output-picture-telemetry 通过，home-glass-dock 中 test_build281_shared_card_touch.py 的 Swift 边缘手势夹具无法解析完整 CGRect/CGPoint API（仅 import Foundation），未进入正式 Xcode 编译，无 IPA。

修复：在边缘手势、裁切及主题/Wi-Fi 几何夹具中增加条件导入 CoreGraphics，Apple 平台显式导入、Linux 保留 Foundation 几何支持。未删除或降低任何断言或 CI 门禁，生产 Swift 不改，App/Widget 版本递增292。实际 Apple SDK 复测待执行。

本地 Linux Swift 6.2.1：test_build281_shared_card_touch.py、test_home_glass_dock.py（含嵌套手势、主题、Wi-Fi 回归）、test_pending289_home_crop.py（Swift5/6 共46400）、test_derplay_build_version.py 均退出0；其中手势5042、主页22630、颜色4096、透明度2525、动画6060等模型通过。版本脚本合成 IPA 仅测试夹具。无正式 IPA、未运行 Apple Full、真机或全量CI。

交付规则：用户要求后续不附带日志。新包移除独立编译/设备/测试原始日志、日志压缩包及运行过程记录；保留源码及完整 Git 历史、历史任务/交接文档、源码差异、测试摘要、Windows 工具及校验。历史文档中的日志位置是历史引用，相关原始证据不再随包；旧包未修改。未推送远程。运行中切换互联模式后的设置项目/编辑作用域同步依然未完成，OEM 及其他累计功能不改。原38项正式任务保留。

---

# Build291 — Build290 Full 前置门禁修复
基线 a6fd82b39e499455d6e19b53d5fe5f38474982a4；实际 Run 53145647273 attempt1，Xcode 26.6 (17F113), Swift 6.3.3。Ubuntu 七项预检和 output-picture-telemetry 通过；home-glass-dock 在 line305 旧裁切调用签名断言失败，未进入 Xcode 正式编译，无 IPA。
修复：更新断言至实际 previewSize 参数调用，增加主页尺寸采集及 picker 参数传递断言。保留原门禁，不改生产业务 Swift 代码；App/Widget 版本递增291。
本地首次修正后 home-glass-dock 退出0；追加两条断言由 crop 专项独立验证，crop 专项 Swift5/6 共46400组退出0。追加断言后的并行完整复测及版本脚本超时中断，保留部分日志，不计为通过；版本脚本合成 IPA 仅夹具，不是正式 IPA。Apple Full、真机未验证。
Build290 已知的运行中互联模式设置项目及编辑作用域同步仍未完成；OEM 遮罩及其余累计修改保留。原38项正式任务及历史台账不变。不远程推送。

---

# Build290

详见 `docs/Build290-Tasks.md`。累计补丁交付，运行中互联模式设置同步尚未完成，Apple Full 待验。

# Build289

详见 `docs/Build289-Tasks.md` 与 `docs/Build288-Pending-Changes.md`。本轮累计交付，Linux定向回归及Swift语法通过；Apple Full及真机待验，无正式IPA。原38项正式任务不变。

# Build288

详见 `docs/Build288-Tasks.md`。Build287 真正 Apple Full 编译失败；Build288 定向修复及 Linux 语义检查通过，正式 Apple Full 与 IPA 待验。

# Build287

详见 `docs/Build287-Tasks.md`，原38项正式任务不变，实际原生渲染及Apple Full待验。

# Build286

详见 `docs/Build286-Tasks.md`，原38项正式任务不变。Linux定向测试及语法解析通过，真实 UIKit/Apple Full/IPA待验。

# Build285

原生 Clear 色调、保留主页背景元素、菜单原生开关候选修复与有界诊断。详见 `docs/Build285-Tasks.md`；正式编译和真机待验。

# Build284 最新交付

详见 `docs/Build284-Tasks.md`（原38项任务及历史状态不变）。

# Build283 最新交付

详见 `docs/Build283-Tasks.md`；原生液态玻璃统一展开、实际顶底对称间距、收藏共用容器及历史媒体断言修复。完整交付 `DerPlay0.9.9bulid283.zip`。本地11项通过，Apple Full、IPA及真机待验。

---

# Build280 最新交付

详见 `docs/Build280-Tasks.md` 与 `docs/Stability-Clean-Register.md`；通用亿连原生直通、玻璃卡片及稳定性修复。Apple Full和真机验收未完成。

---

# Build279 最新交付

详见 `docs/Build279-Tasks.md` 与 `docs/Stability-Clean-Register.md`；完整交接包 `DerPlay0.9.9bulid279.zip`。本地机制验证通过，实际Apple Full及车辆验收待执行。

---

# Build278 最新交付

稳定性优先修复详见 `docs/Build278-Tasks.md` 与 `docs/Stability-Clean-Register.md`。完整交接包 `DerPlay0.9.9bulid278.zip`；实际Apple及车机待验证。

---

# Build258 最新交付索引

取消普通一键部署的仓库可见性限制，详见 `docs/Build258-Tasks.md`。版本 0.9.9 Build258；一键包 `DerPlay0.9.9bulid258.zip`。

---

# Build257 最新交付索引

一键上传、空仓库与未跟踪文件恢复：详见 `docs/Build257-Tasks.md`。版本 0.9.9 Build257；一键包 `DerPlay0.9.9bulid257.zip`。实际 Windows 网络及云端运行待验收。

---

# Build256 最新交付索引

CI 单 Mac Runner 架构及排队诊断：详见 `docs/Build256-Tasks.md`。版本 0.9.9 Build256；一键包 `DerPlay0.9.9bulid256.zip`。真实 macOS 编译及云端耗时待用户执行。原历史记录如下。

---

# Build025 LockScreenUI

- Lock-screen-inspired control card: 174pt regular / 150pt compact; 32pt corner radius. Mode title opens existing mode selection, star and gear actions retain their 52pt targets, 150pt target width and 80pt height red/green center capsule. Preview/status retain adaptive geometry.
- Progress is phase-based, not an actual percentage. Local video readiness or external sender telemetry / explicit peer acknowledgement controls the flowing highlight; sending does not prove the remote display is visible.
- Background photo picker and image color rendering are implemented. The public MPNowPlayingInfoCenter is scoped to the application's own available Now Playing metadata, not a general reader of other music apps. Cross-app album artwork is NOT implemented/verified. A selected fallback photo (or the previous crimson theme) remains usable.
- This is a visual approximation, not Apple's private lock-screen UI implementation. On-device appearance and layout need verification.
- Linux cannot build the full iOS project: earlier swift build stopped on missing CommonCrypto/CommonCryptor.h. Swift parsing and targeted checks do not substitute for Xcode. No IPA or remote dispatch.
- Source version remains 0.9.9 Build025, not Build026 (the previous raw ZIP name was incorrect).

## Build259
按用户真机反馈退役无效图标大小及物理宽度调节，使用原生 CarPlay 智能显示缩放（系统支持时）。保留原有 200 mm 兼容默认声明、实际像素、Safe Area 和协议诊断；旧收藏和浏览器记录不会恢复已退役字段。详见 docs/Build259-Tasks.md。
