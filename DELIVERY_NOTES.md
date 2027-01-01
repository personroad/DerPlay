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
