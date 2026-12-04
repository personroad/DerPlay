# R451 CI compile fix — controller-owned preview dimension memory

The first GitHub Actions Apple build for `build/0.0.1-build18-r451` reached the Swift compile stage and failed only because `ReceiverViewController.swift` referenced `homePreviewDimensionMemory` at lines 2100, 2104 and 2120 without declaring a controller-owned instance. The `HomePreviewDimensionMemory` type itself was already present in the same source file. The fix adds exactly one `private let homePreviewDimensionMemory = HomePreviewDimensionMemory()` beside the receiver dependency and adds a regression assertion that the controller owns exactly one instance. No preview geometry, persistence key, mode selection, renderer, layout, animation, protocol, audio, signing or workflow behavior is changed.

The uploaded Xcode 26.2 / iOS SDK 26.2 build log reported no other Swift errors; existing deprecation and integer-conversion diagnostics are warnings. This source correction is a candidate pending a fresh GitHub Actions build. Do not treat the prior failed run as a successful IPA or device acceptance.

# R431 / Build18 — fix R430 Apple compile errors and reduce CI duration
User R430 GitHub Actions run commit 78dab30 failed exit 65 after 8m35s (job 8m29s), using Xcode 26.2 / SDK 26.2, Swift 6.2.3. Original logs in docs/evidence/R431/ci-r430/. Two errors: ReceiverViewController.swift:869 incompatible UIHostingController<DerPlayGlassDashboard> vs HomeDashboardHostingController assignment; :2378 missing deviceID on temporary ReceiverConfiguration. Fix weak reference to the factory's base hosting controller type (sizeThatFits remains available); supply empty deviceID solely for isolated preview geometry, never sent. No changes to R430 animation behavior, protocol, credentials, signing or Build18.
User authorized optimization of CI time. R430 full discovery 854 tests 130.947s; Swift package build 27.31s and 7 PairSetup cases 52.338s; identity DER and Apple import ran twice. New workflow performs preflight/inventory/project consistency, generates package project and verifies inventory again, compiles actual Release unsigned arm64 app BEFORE long regression. Disable compiler index store (no runtime optimization change), add Xcode build timing summary. After successful Xcode, two bounded independent lanes on one runner: complete unittest discover (includes identity import) and original 24 standalone Swift compile/run gates, all seven PairSetup tests (parallel 2 workers, 2 compilation jobs), 11 audio smoke suites. Removed only duplicate direct Python executions covered by discovery; project-consistency early check intentionally retained to prevent regenerating stale project. Join both exit statuses, any failure blocks Package and IPA verification/upload. Separate logs, timing reports, original strict checks retained. No cache or test skipping. Actual successful-run savings not measured; ARM64 runner queue notice external.
180 focused Python/static/integration tests passed, including actual Bash lane join simulated success and each lane failure, source inventory, project consistency, YAML parse and Bash syntax. No Swift/Xcode available locally, full regression/IPA/true speed and device acceptance pending. Deploy user-only candidate branch build/0.0.1-build18-r431. Inherit corrected CRLF Windows launcher (Git for Windows detection and pause), R430 source candidate animation, R428 and R429 behavior. No remote push.

--- Previous history ---

# R430 / Build18 — coordinated dashboard and fullscreen exit
User feedback: settings card position/content changes have no transition; fullscreen-to-home animations are inconsistent, especially abrupt preview bottom edge expansion/reset.
R430 uses a measured explicit dashboard host height and an outer UIKit home transaction to update dashboard and preview together (0.4s, beginFromCurrentState). SwiftUI status, mode and optional content animate with Reduce Motion support. The preview sizing policy uses target dashboard height instead of current animated bounds. During native portrait exit, commit home column, dashboard height, preview and toolbar destination inside the same UIKit transition coordinator, while retaining the persistent video host, existing root ownership IDs and touch gates. Same-orientation exit uses a single native card layout animation. Settled unmount is a guarded fallback, not a second planned resize. Preserve R428 upright sizing and R429 waiting/live geometry prediction. No protocol, HID, audio, decoder, version or strict CI changes.
134 focused Python static/integration tests passed. Preflight and current source inventory passed. Historical R427 tests asserting post-completion unmount updated to match user-directed new coordinated behavior; initial failures and stale modifier-order assertions logged. Swift toolchain absent: production Swift model tests, Apple SDK compilation, full suite and iPhone visual acceptance not executed. Check real iPhone rotation and interruption, bottom edge, settings card insertion/removal, Reduce Motion, same-orientation exit, touches and PiP. Regressions may still exist until real device confirmation. Candidate branch build/0.0.1-build18-r430, user-only deployment, no push.

--- Previous history ---

# R429 / Build18 — startup preview continuity
User reported different waiting and live preview heights and no smooth transition, with paired iPhone screenshots (same width, approximately 400px vs 464px height). R428 remains parent. Source confirms waiting sizing used full raster while eligibleInlineCrop requires displayedVideo and verified decoded raster; prior animation was suppressed by changes in crop.
R429 shares the exact startup geometry snapshot and measured safe-area computation with the waiting-card prediction. The idle card predicts its operation rectangle from current settings and matching measurements; pending start uses the immutable session rectangle. Live actual cropping still requires matching decoded raster and presentation aspect. If real geometry cannot be predicted or differs, visible home resizing animates with the existing 0.4s UIKit animation even when crop changes. Commit waiting layout before the row switch, fade the existing renderer in over 0.25s, reset alpha on stop, respect Reduce Motion. R428 upright aspect-preserving height cap, dashboard/footer widths, fullscreen, protocol/HID, audio and single renderer preserved.
119 focused Python integration/source tests passed; Preflight and current source inventory passed. Initial run exposed old assertions sensitive to the newly committed waiting layout and missing swiftc; test-selector attempt also logged. Swift production-model tests, full regression, Apple SDK typecheck, IPA and visual/device acceptance not run. This is a candidate, not a release. Validate waiting/first frame with known and unknown safe area, start and stop repeatedly, portrait height-limited preview, fullscreen and touch, Reduce Motion. User-only candidate branch build/0.0.1-build18-r429. Strict CI unchanged, no push.

--- Previous history ---

# R428 / Build18 — portrait preview height cap
User: 把预览框的竖屏CarPlay画面改成当预览画面将要把设置卡片挤到启动按钮之前，对预览框进行高度限制，此时可缩小预览框宽度保持画面比例一致。其他时候则对预览框进行宽度限制。
R428 supersedes R426 portrait-preview rotation behavior. The full-width home row remains, but actual live and waiting pictures are centered and aspect-preserving. Portrait natural height = column width / source ratio. Cap it at the measured scroll viewport minus dashboard height, top/bottom insets and preview gap. No measurement yet: use natural size, then reconcile. No available space: collapse preview and preserve scrolling. Landscape/square maintain width-first sizing. The footer and dashboard widths stay unchanged. No wire, HID, fullscreen, PiP, audio, decoder or external raster changes.
70 focused Python source/integration checks pass, preflight and current source manifest pass. The updated Swift production policy test is included but not executed: swiftc is unavailable. No full regression, Swift syntax/typecheck, Xcode, IPA, device acceptance or remote push. Historical R427 test evidence remains historical. Test on iPhone with portrait raster, different settings card heights, live/waiting transitions, short viewport, touch, fullscreen entry/exit, and landscape raster. Keep Build18, strict CI unchanged. Candidate branch build/0.0.1-build18-r428; only user executes public deployment.

--- Previous history ---

# R427 当前候选 / Build18

# DerPlay R427 / Build18 — native root rotation repair

## Candidate status

R427 is a source candidate based on the pristine R426 delivery. It is **not** an Xcode-built IPA and has **not** passed iPhone visual acceptance.

## User-visible defects addressed

The target is the portrait-home ↔ landscape-fullscreen transition on the local iPhone path:

- A different flat/black colour appearing around the screen edges during rotation.
- The start/stop control being independently repositioned or resized while the root view rotates.
- The video card/renderer being split from the rest of the interface, causing visibly separate movement or misalignment.

## Production changes

- `App/AppDelegate.swift`: install a window-level gradient backing before the window becomes visible; keep the navigation backing transparent.
- `App/DerPlayGlassUI.swift`: add the window backdrop gradient and suspend `ConnectionControlLayer` frame reconciliation while the root scene is rotating.
- `App/ReceiverViewController.swift`: freeze home-column and toolbar reflow during root geometry ownership; keep the persistent fullscreen video host mounted through native exit rotation; only unmount after UIKit's transition completion; use UIKit's destination geometry for the fullscreen video surface.

The implementation continues to use `UIWindowScene.requestGeometryUpdate` and `UIViewController.viewWillTransition`. It does not replace the system rotation with independent per-control transforms.

## Verification completed in this environment

- All 229 `Tools/derplay/test_*.py` modules executed independently: 229/229 passed.
- Those modules contain 846 Python `unittest` cases; the executable identity DER smoke also passed.
- Rotation/home-preview focused regression: 76/76 passed.
- A further focused integration run: 68/68 passed.
- R426 home-preview production sizing policy: 914 assertions passed.
- R411 persistent host geometry: 523 assertions passed.
- R409 preview reconciliation: 266 assertions passed.
- R349 pane-layer geometry: 31,238 assertions passed.
- Browser initial geometry: 17/17 passed.
- `Tools/derplay/preflight.py`: passed.
- `current_source_integrity.py verify DerPlay/R337-current-source.json`: passed.
- Swift frontend syntax parse for `AppDelegate.swift`, `ReceiverViewController.swift`, and `DerPlayGlassUI.swift`: passed.
- Fresh project generation and project-consistency comparison: passed.
- R427 patch dry-run against pristine R426: all 9 files matched and applied cleanly.

The test modules were run independently in batches rather than as one monolithic `unittest discover` process. The platform-specific Apple Security/CryptoKit identity-import smoke was not run because this environment is Linux; the cross-platform identity DER smoke passed.

## Build and device limitations

- This environment is Linux and has no `xcodebuild` or iOS SDK.
- `swift test --filter PairSetupTests` cannot build the package here because the Linux toolchain lacks Apple's `CommonCrypto/CommonCryptor.h` header. This is an environment limitation; it is not evidence of an iOS build result.
- No IPA build, install, or iPhone visual animation test is claimed.

## Required next validation on macOS / iPhone

1. Run the existing strict `Build DerPlay unsigned IPA` GitHub Actions workflow on the R427 source.
2. Confirm the iOS 26+ SDK build and IPA verification pass.
3. On iPhone, record portrait-home → landscape-fullscreen and exit, checking all four edges in light and dark appearance.
4. Repeat with interrupted/cancelled entry and exit.
5. Confirm start/stop control position/size, video continuity, fullscreen touch mapping, PiP, and previously accepted home UI.

Do not promote the candidate or call it delivered until those checks are complete.


--- 以下保留历史构建及接管记录 ---

# R424 当前接管（Build18）
R424 基于 R423 主页布局候选，只修复用户上传的 GitHub Actions 失败日志中两条过时测试断言：生产 SwiftUI 已将 `rows` 包装为 `expandedRows = rows.frame(maxWidth: .infinity, alignment: .leading)`，并在该包装层应用 iOS 26 glass、降低透明度实色背景和旧系统 ultra-thin material；旧 `test_r88_glass_hierarchy.py` 仍断言修饰符直接挂在 `rows`，造成两项误报。R424 更新测试以验证 `expandedRows` 及其宽度扩展语义，不关闭或跳过测试。没有修改任何生产 Swift 文件、CarPlay 协议、连接状态机、音视频路由、触控转发或渲染器所有权。
精确失败测试 2/2、焦点 UI 46/46、构建工作流 7/7、冻结基线 2/2、CarLife 启动 5/5、品牌 3/3、浏览器尺寸 3/3 通过；Preflight 与当前源码清单通过。重新运行全量 unittest discover 在本地 300 秒执行上限内未完成，不宣称全量通过。GitHub Actions 尚待 R424 重跑；本环境未执行 Apple Xcode/iOS SDK 编译、未生成 IPA，也未进行真机视觉验收。Build18 不变，候选标识 R424。

---

# R423 历史候选（Build18）
R423 基于用户提供的 R422 源码包，修复首页 UIKit/SwiftUI 混合布局的固有宽度收缩：SwiftUI 仪表盘卡片先扩展至可用列宽再应用玻璃材质；降低 host/stack 横向 hugging 与 compression resistance；将 host 宽度绑定到主 stack；主列至少扩展到 viewport -32pt，并保留 720pt 最大宽度；启动/停止按钮仍与同一主列同宽；预览比例仍使用实际协商 raster，不写死比例。没有改 CarPlay 协议、连接状态机、音视频路由、触控转发或渲染器所有权。R423 在 GitHub Actions 的 834 项 unittest 中有两项 `test_r88_glass_hierarchy.py` 断言仍使用旧局部变量名，具体见 R424-START-HERE.md。

---

# R404 历史记录（Build18）
R404 基于 R403。P0 CP-FS-001 / CP-HOME-INDICATOR-001：现有几何报告仅记录 inset，不能区分布局底部预留与 resizeAspect 留白。本轮在实际 constraint 常量确定后记录计划 surface 矩形，复用 aspectFitRect 计算 layoutBottomGap / aspectFitBottomGap（pt）；无有效视频尺寸标 unknown。仅诊断，不是实际像素、远端壁纸或真机测量，不改变布局、安全区、HID、OEM、Zoom、解码、连接策略。多区域也按实际计划常量报告，既有 multiRegion 标志保留。若两项均为0仍有黑边，应核对远端视频内容及实际 UIKit 布局，不宣称根因已证实。
本轮 52 项 unittest（含新增2项，其中6条运行 Swift 几何断言）通过；修改源码 Swift frontend parse、Preflight、当前源码清单通过。未全量回归，无 Apple SDK/Xcode、IPA、Windows、真机。R396暂定声明基线，R395/R396历史冲突待核；不升 Build、不推送、不正式部署。
下一步：Apple SDK 编译及真机验证；停车后进入/退出全屏，复制原有全屏几何报告，查看稳定且非多区域样本的两项底边间隙，结合屏幕录制和真实内容确认原因。保留210项历史需求及全部历史证据。
双包：simple-delivery 根目录恰好五项（private、test-logs、all-in-one、SHA256、README-交付说明.txt）及独立同字节 all-in-one；未过门禁锁定。上传总包或 private 即可接管，无须提示词。先验证 MANIFEST.sha256，再读 AGENTS.md、AI-HANDOVER.md、docs/DERPLAY_TASKS.md、docs/USER_REQUIREMENTS_CANONICAL.md、PROJECT_REQUIREMENTS.md、docs/FAILED_APPROACHES.md 及 docs/evidence/R404/current-verification.txt。

--- 历史记录 ---
R402 / Build18：基于 R401。正常模态退出及延迟方向恢复增加 2 秒代际守卫超时；真实转场结束后重新安排保护，活动转场不解锁，复用既有布局校正和触控门禁。没有改 HID、协议、视频解码、OEM 或连接。新增4项静态检查及71项相关历史专项全部通过（75项合计）；修改 Swift frontend parse、Preflight、源码清单通过。本轮未重跑全量，R401的774项仅为父版本证据。无 Apple SDK/Xcode、IPA、Windows或真机验收；不宣称触控根因已证实，不升 Build、不推送。R396为暂定声明基线，历史R395/R396冲突仍待发布记录核对。

---
R400 / 0.0.1 Build18 编译候选：TCP 终止回调去重；完整回归存在 44 项 swiftc 环境错误，尚未通过门禁，不授权部署。最新正式基线 R396。

# 源码构建说明 / Build from source

当前开发检查点：DerPlay 0.0.1 Build18 R424（R423 CI 测试断言对齐候选，未正式交付）。R424 仅更新 `test_r88_glass_hierarchy.py`，使玻璃材质与宽度扩展测试验证实际 `expandedRows` 包装层；生产 Swift 代码保持 R423 不变。精确失败测试 2/2、焦点 UI 46/46、构建工作流 7/7、冻结基线 2/2、CarLife 启动 5/5、品牌 3/3、浏览器尺寸 3/3 通过；Preflight、源码清单通过。全量 unittest discover 本地执行超时，未宣称全量通过；GitHub Actions 待重跑，尚无 IPA 或真机验收。

历史 R396/R404：真实屏幕比例、连接前原生横屏安全区测量、App 原生方向协调、安全操作区预览与 HID 映射候选；本机预览抑制 BMS 卡片，首页滚动手势依赖固定在预览容器。Linux 206 个模块分 10 组回归 748/748 通过，成功组耗时 102.435s；Swift 触控模拟 2137 条断言、修改源码语法、Preflight、当前源码清单通过。R395 真机壁纸到边、整机方向、退出后触控及区域设置仍未验收；R396 未执行 Apple SDK 编译及真机，不代表修复已获验收。未修改线上仓库。应用版本与构建号仅来自 `App/Info.plist`。

GitHub Actions 使用 iOS 26 SDK 或更新版本的 Xcode。工作流固定 `actions/checkout` v7.0.1（`3d3c42e5aac5ba805825da76410c181273ba90b1`）与 `actions/upload-artifact` v7.0.2（`cf430e030ddbb5b0abf93d22962f4752f3646cd9`）的完整提交 SHA。最低部署目标为 iOS/iPadOS 16.0。构建时必须使用同一版本源码与资源。

```sh
python3 Tools/generate_project.py
xcodebuild -project TDSCarKit.xcodeproj -scheme TDSCarKit \
  -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath build/source
```

用于自己的设备时，在 Xcode 设置自己的开发团队与 Bundle ID 并签名。生成脚本保留本地选择，也可用 `TDS_DEVELOPMENT_TEAM` 与 `TDS_BUNDLE_IDENTIFIER` 配置。源码的开发团队为空，不包含 Apple 签名材料。

源码不包含配件认证身份、私钥或证书。没有身份仍可编译，但实际本机 CarPlay 连接需要有效身份。可把自己的 `certificate.p7b`、`leaf.cer`、`private.x963` 放到 `App/BundledIdentity/` 后重新生成工程，或通过 `Documents/IdentityImport` 导入 Keychain。本源码候选不保证任何已发布 IPA 的身份资源配置；身份材料不属于代码许可证的授权范围。请勿将凭据提交到公开仓库。

English: use the same source revision and bundled resources. Run the commands above for an unsigned arm64 Release build, or configure your own team and bundle identifier for device signing. Accessory credentials and Apple signing material are excluded. The project can compile without credentials, but a working CarPlay session requires a valid accessory identity. Local identity resources can be staged before running the generator; they must not be committed to a public repository.

The combined distribution is AGPL-3.0-only. See `LICENSE`, `THIRD_PARTY_NOTICES.txt`, `LICENSES`, `ThirdParty`, `App/KCP-LICENSE.txt` and `App/ANTBMS-LICENSE.txt`.
