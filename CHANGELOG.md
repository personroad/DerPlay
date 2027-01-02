# Build295 — 设备能力、原生协商及媒体生命周期累计交付

基线 Build294 `db7dd55`，完整合并九轮累计补丁（48文件 +1981/-170），版本升至295。包含浏览器预协商、三态能力、/info与SETUP证据、逐记录视频编码、SPS证据、音频SETUP生命周期、CarLife/通用亿连触控与缓冲隔离、控制连接写入超时及末帧调度精简。详细任务、保护范围、未闭环事项见 `docs/Build295-Handover.md`；九轮源码记录见 `docs/Build294-Pending-Capability-Stage1-3.md`；本次复测见 `docs/Build295-Verification.md`。不提前销项，不含原始日志或正式IPA，未远程推送，Apple Full/真机仍待验证。

---

# Build294 — 确认线稿、灰底 OEM 实验、默认值及自由画布

基线 Build293 `40ad135967d3616c78948ecd1ebe492af5bea82f`；合并最新累计 `pending-display-defaults` 补丁，并实施本机原生音频和画布菜单整理。保留 Build293 及以前的累计功能、原38项正式任务和完整历史。

| 专项 | 实施状态 |
|---|---|
| 互联模式 K、车辆设置 A、画质 HD | 独立 UIKit 矢量绘制，不依赖 SF Symbols 符号存在；28pt 原底板及菜单布局保留，真机待核对。 |
| OEM 灰底实验 | 汽车历史 DerPlayVehicleDay、两轮车历史 DerPlayVehicleScooterNight 缩放至120×120（DerPlayVehicleScooterGrayOEM）；默认完整 PNG，prerendered=true；自定义优先、旧遮罩保留、按钮逻辑不变。深色和透明效果待真机，不能保证。 |
| 画面默认 | 共用画质标清、编码自动、帧率自动、Dock 自动、比例自动；不再首次写入60 FPS；显式已保存值保留。固定协议专用车型原限制保留，通用亿连已有自动FPS缺省不变。 |
| 本机音频 | 本机发送模式隐藏原生音频入口，生效策略固定 false，即使历史收藏为 true；系统音频回退链路保持。其他模式音频入口和保存作用域保留。 |
| 自由画布 | 原 CarPlay 区域定义更名，迁入 Dock 和原通用画面比例；固定画布显示自动只读；CarLife 原自动尺寸方向移入并改名画面旋转，首项自动，保留原保存键和协商；iPad 原方向控制也迁入。其他模式显示自动只读，未实现横竖屏手动切换。保留原区域编辑器及保存。 |
| 待办 | 运行中切换互联模式后设置项和编辑作用域同步仍未完成；非 CarLife 全模式可编辑画面旋转仍未完成，需验证原生画布、真实车机请求、触控和固定协议尺寸；不强行交换宽高、不增加转码。桌面软件图标切换仅讨论，未开发。 |

本地验证：Swift 语法及 git diff --check；test_connection_settings_layout.py（1000事务及新菜单/资源静态断言）最终退出0；test_startup_progress_wiring.py、test_audio_capability_admission.py、test_derplay_dock.sh（6 OEM plist、713 Dock等）、test_connection_profiles.py（76模式684断言）退出0。历史 test_recovery29_compatibility_trials.py 首次因提取旧亿连分支失配编译失败，修正为真实 fallback 分支并更新本机音频期望后退出0（10组报文、24音频断言）；没有修改亿连生产协议。独立实际 Swift 默认值 smoke 退出0（27组明确设置、301个输出编号 Dock、首次迁移及无效值回退）。版本测试输出最终通过信息，但外层超时未取得退出码，不计为完整通过。完整 SwiftPM/Core、Apple SDK 类型检查、Apple Full、真机、全量CI未完成或未运行。合成测试IPA非正式IPA，不交付。未远程推送。

无原始日志交付；保留摘要、源码差异、历史任务、Git bundle、Windows工具和校验。Windows 菜单4、5、7、3。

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

## 0.9.9 Build289

- 合并 Build288 后全部未发布修改：紧凑菜单、独立主题/音乐随动、Wi-Fi待刷新、BMS悬浮窗退役、本机完整BMS、歌词式信息区、菜单逐级返回/外部直接收起。
- 画质/编码/帧率重新排列，统一通用车辆图标，退役浏览器车机屏幕管理及CarLink车辆按键。
- Linux定向回归通过；Apple Full及真机待验。

## 0.9.9 Build288

- 修复 Build287 主题 RGB 插值的 Swift actor 隔离错误；强化保留生产 actor 上下文的语义回归，主题颜色及玻璃设计不变。
- 正式 Apple Full 待复测。

## 0.9.9 Build287

- 共享夜间 Regular 内的轻微分组，固定首次菜单图标外观，关闭前清理菜单内容。
- 主题入口及10款渐变预设，保留自动封面取色和自定义背景；日志及二维码外围分组适配。
- 真实原生渲染待验。

## 0.9.9 Build286

- 主页原生 Clear、菜单固定深色 Regular；停止透明度/tint实验，原生材质与几何同步过渡。
- 拖动共用几何，固定控制槽和内容高度，取消/释放后落定；设置精简及反馈/联系作者玻璃适配。
- 封面取色与启动玻璃默认启用；保留非 UI 既有功能。

## 0.9.9 Build285

- 删除失败的局部黑白衬底，统一原生 Clear 色调、保留主页覆盖层级；菜单浅色语义墨色、原生开关余量与几何揭示。
- 增加启动等待、封面渲染与菜单动画限量诊断；真机及 Apple Full 待验。

## 0.9.9 Build284

- 菜单展开前后保持同一原生玻璃样式；局部自适应衬底与高对比度文字改善 Clear 菜单可读性。
- 保留原对称布局、收藏及控制槽；实际苹果光学效果待真机。

## 0.9.9 Build283

- 同一张原生液态玻璃卡片从Clear向Regular过渡，支持下拉反向，固定底部槽位与对称外距。
- 收藏、连接设置及软件设置共用展开容器；保留收藏数据和兼容回退。
- 修复旧媒体测试断言，生产协议不改；正式Apple/真机待验。

## 0.9.9 Build279

- 通用亿连兼容编码只消费一次新画面，按媒体修订号隔离；实际等待的114才允许生产端溢出恢复。
- 本机预览复用正式版必要诊断，删除重复统计和CPU采样。
- CarLife视频/控制连接退休清理旧视频队列；保留音频暂停语义。
- 不修改原生帧率及协议声明，必要兼容路径不变；真机及Apple Full待验。

## 0.9.9 Build278

- 修复本机预览关键帧绕过12帧积压上限的问题，已有队列排空到安全水位后才请求恢复。
- 通用亿连原生直通：同一114需求中不因IDR到达后再次溢出而反复恢复；保留必要GOP/帧率声明及专用车型。
- CarLife现有超时退休记录未完成写入；保持超时、音视频处理及认证不变。
- 停止未经证实的最低/动态帧率专项；Build278实际Apple和真机验收待执行。

## 0.9.9 Build277

- 修复Build275合法通用亿连帧率声明修改与历史固定哈希门禁冲突；同时固定当前完整字节，保留历史还原及原生Safe Area/物理尺寸验证。
- Windows CI诊断优先记录实际执行步骤失败，保留平台容量提示；更新旧CarLife反馈静态检查。原生音视频逻辑、Full门禁定义均不变；Apple双架构Full待执行。

## 0.9.9 Build276

- 原生CarPlay事件通道：仅在新TCP事件连接被正式接纳时重置RTSP解析缓冲，隔离旧连接的不完整响应；保留既有验证、CSeq、加密、关键帧及音视频策略。
- 专项第四阶段：不增加未经证实的动态码率、画质或帧率反馈；完整Apple/真机验收待执行。

## 0.9.9 Build275

- 通用亿连：区分REQ16实际FPS、直通参考上限、备用编码目标及实际TCP输出；无明确上限时取消无效私有速率统计。首次画布预检不再让rawFPS覆盖通用亿连手动上限；专用车型不变。

## 0.9.9 Build274

- 通用亿连114：取帧成功或队列关闭后取消已经无效的超时任务；保留真正超时、NO_FRAME、FIFO/GOP边界及实际TCP完成事件。
- 复用发送统计窗口，新增实际处理114间隔、取帧时已有队列、写入至下一处理114及实际队列字节快照；不把本机遥测当作车机显示或网络单向延迟。
- 保留专用车型、音频及原生协商；实际积压改善、Apple SDK及真机待验证。

## 0.9.9 Build273

- CarLife音乐PCM：保留采样节奏和容量边界，排空时原子退休工作者并保留下一采样期限；不再安排空回调。
- 增加计划等待和额外等待的窗口统计；不以本地发送代替车机实际播放。
- 真机最小缓冲、Apple SDK及完整回归仍待验证。

## 0.9.9 Build271

- 修复媒体门禁两处已废弃的 FFmpeg 帧同步参数；保留真实码流逐帧等价检查。
- 统一22项独立门禁及媒体门禁功能命名、日志及状态清单；19项F04覆盖不变。生产媒体逻辑不变。
- 真实Apple CoreMedia运行、Full及真机验收仍待执行。

## 0.9.9 Build270

- 修正 CoreMedia 延迟分配引发的 -12707；保留最终缓冲区直接写入，样本失败等待关键帧及恢复节流。
- Darwin 实际 CoreMedia 测试与 Linux 延迟分配夹具隔离；修正 Intel lipo 参数顺序及 F04 音频暂存准入测试，保留所有门禁。
- 本地媒体及 F04 可移植门禁复测通过；正式 Apple SDK、Full CI、实际显示及性能待验收。

## 0.9.9 Build269

- 新增四种通用模式 Build261/268 真机配对测量计划、空白证据模板及离线校验/汇总工具；生产媒体链路不变。
- 未取得 Apple 设备及车机测量数据，第8项保持待验收。

## 0.9.9 Build268

- 保留浏览器输出入队前的本地微秒时间，避免WebCodecs及timed MSE时间戳和GOP时龄掩盖异步处理延迟；保护反向及未来时间边界。
- 完成四种通用模式时序源码审查，保持原生视频PTS未知、RTP样本计数、CoreMedia Host Clock、CarLife及亿连时序，不新增时钟或字段。
- 定向回归通过；真实协议映射、Apple SDK、设备同步及性能仍待验收。

## 0.9.9 Build267

- 通用亿连导航尾包由5ms轮询改为等待真实写入完成及writer退役事件；专用车型保持原路径。
- 保留PCM样本时钟、末尾部分包、STOP顺序及通话抢占；新增Swift Core端到端回归，覆盖阻塞、失败、断连及同源追加。
- 正式Apple SDK编译、车机实际播放和性能仍待验收。

## 0.9.9 Build266

- 本机视频样本直接写入最终 CMBlockBuffer，删除完整长度前缀中间 Data 及第二次载荷复制；保留 CoreMedia 样本格式、Host Clock、原生显示层、格式切换与关键帧恢复。
- 增加 AVCC/HVCC 连续内存写入器及真实 H.264/H.265 样本字节/解码像素等价测试。
- Apple SDK 编译、iOS 真机显示及实际内存/性能收益仍待验证；Linux CommonCrypto 缺失不等同 Apple 构建结果。

## 0.9.9 Build025

- 统一实际输出画面统计：按各协议最终成功写入/发送完成证据报告尺寸、编码与帧率；未知数据不伪造，不代表车机 ACK 或实际解码显示。
- 五种通用互联模式隐藏本地 BMS 画面，但保留 BMS 采集、记录及其他数据用途。
- CarLife 首次发现增加网络接口、UDP 发送及 errno、Socket 释放诊断；不改变发现协议及扫描节奏，根因仍待真机日志确认。
- 通用亿连增加首次真实画布预协商，优先在原生 CarPlay 启动前取得车机画布；超时保留兼容回退，实车验收待完成。
- 增加对应 CI 门禁及回归测试；正式 Apple Xcode/Rust 编译和实车验收仍需执行。

## 0.9.9 Build024

- 统一连接设置分组及画面入口，按协议能力显示参数；优化 Wi-Fi 预设、实时活动/BMS、项目反馈和作者联系页面；删除独立视频投送模式及 HLS 实现，保留系统镜像与原生 CarPlay；修正亿连状态、车辆信息显示并增加本机帧率/编码统计。

## 0.9.9 Build023

- CarLife音频TCP积压改用真实发送完成事件或原有队首过期截止时间，不再10ms轮询。保留原采样时钟、容量及音频回退。
- 实际音频通道写入超时退役后立即更新就绪状态，避免旧通道队列滞留。
- 增加生产Link与音频发送路径的聚焦Swift回归；Apple正式编译和真机待验。

## 0.9.9 Build022

- CarLife当前协议：发送端无待发送TCP字节时，不再仅因源AU在本地等待超过120ms而丢弃真实帧；保留实际积压、GOP恢复及旧版行为。
- 扩充真实视频转发回归并加入独立CI；不增加队列、时钟、重试或伪帧。
- 保留Build019/020亿连精简及Build018音频策略。其余额外策略已审查，缺乏设备依据的部分暂不删除，正式Apple/真机待验。

## 0.9.9 Build021

- 修复 PxcConnection 中 `@discardableResult` 错误应用于计算属性的问题；将其恢复到 `waitForH264Request()`。
- 增加 Swift 5 语义类型检查门禁，覆盖 PXC 属性/函数声明形态，并用负向夹具确认编译器会拒绝错误属性用法；完整 iOS 目标仍由正式 Xcode 编译进行语义检查。
- 保留 Build020 亿连单一有界 H.264 发送 FIFO、GOP/代际/114 协议处理；不修改 CarLife 音频时钟与缓存。
- 冻结 Build018 已验收音频回退策略。此次为编译修复，不代表 Apple 正式编译或实车验收已通过。

## 0.9.9 Build017

- 无麦克风车机默认恢复车载播放兼容声明；真实车机录音仍受能力门禁。新增停车测试用语音角色显式零、全部显式零两种声明。实际 iOS 路由待真机，不能保证通话或 Siri。

## 0.9.9 Build016

- 普通CarLife及通用亿连原生启动前等待真实麦克风报告；未知保持兼容。
- 现行报告与已发送的原生输入声明不一致时，仅在无活动语音流、前台非通话的安全边界尝试一次重新连接。
- 保持手动方向、Wi-Fi音频下行及正常车机录音；iOS系统路由仍待真机。

## 0.9.9 Build015 — 原生系统语音路由（待真机）

- 普通CarLife与通用亿连：当前车机明确不提供车载输入时，原生/info省略输入格式，保持全部输出配置；按控制会话冻结声明。
- Siri/电话无车机输入时不启动应用录音，不强制手机/蓝牙输入；保留原生路由协商冲突证据，实际iOS路由待验。
- 保留权限及中断门禁、正常车机语音、Wi-Fi下行、手动方向及通用亿连通话所有权。

## 0.9.9 Build014 — 麦克风能力选择与音频所有权（待真机）

- 尊重CarLife VOICE_MIC及通用亿连supportMic；无车机录音能力时直接进入受iOS权限约束的系统输入路径。
- 输入退役与Siri外放分离；仅在系统明确允许恢复时重试待启动的输入，不绕过中断门禁。
- 通用亿连通话持有type-4时禁止残留音乐抢占；TCP写阻塞尚未证实解决。
- 保留手动方向、Wi-Fi下行及原编解码时钟；旧版CarLife增加认证阶段诊断，连接与首次启动问题仍待验证。

## 0.9.9 Build013 — CarLife 回归修复（待真机）

- 本机自动模式：已认证 INIT 前置，按真实请求建立原生源；4.0提前INIT等待认证，不绕过认证。
- CarLife独立自动尺寸方向设置：车机请求/横屏/竖屏；不是自动旋转识别，不缩放转码。
- 原生首帧明确失败一次恢复、CarLife控制监听恢复核查；语音路径不变。
- 修复浏览器PCM测试夹具、CI超时日志捕获、Windows权限及产物重试。
- 本地测试通过不代表Apple编译或实体横屏验收。

# 0.9.9 Build011

- Browser: remove legacy 30–60 / multiple-of-five fMP4 restriction; accept the existing native 1–60 integer FPS declaration range. Exact nominal sample duration using the LCM of the old container timescale and selected rate; no new source clock or FPS controller. Browser page revision 1.0.20.
- Preserve the previous native FPS declaration only through a necessary automatic browser restart with an unknown refresh rate for the same screen profile. Never report the retained value as a new measurement.
- Generic EasyConn only: based on supplied AA-Bridge 0x72/NO_FRAME behavior, wait up to 200 ms for an actual requested frame, then send a four-byte zero-length protocol response. Do not count it as a video frame or request an IDR. Dedicated instrument behavior unchanged; Wi-Fi peer compatibility remains to be verified.
- Recheck current authorized media connection after asynchronous frame wait; add empty-response counters and qualified closure diagnostics. Do not infer the close initiator.
- Preserve existing CarLife geometry/touch, audio capture and playback, native CarPlay, CarLink and CI monitoring. CarLife physical display-area and iOS call microphone limitations remain open. Add independent media-format regression gate. Actual Apple build and physical-device verification pending.

# 0.9.9 Build010

- CI-only: independent compiler deadline, bounded console relay, CPU/RSS/process snapshots and local atomic status. Timeout/cancellation cleanup and fault injection tests.
- Xcode CAS off by default for diagnosis; optional on/off comparison, existing Release iPhoneOS target and signing settings unchanged. Preserve 42-minute Job and 27-minute Step ceilings; reserve tail budget.
- Upload compile log checkpoint immediately after compile exits, including timeout; live heartbeat and local evidence during compile. Hard runner loss can still prevent upload.
- Record actual Run Attempt where available, separate attempt-specific diagnostic artifacts and log ZIPs; preserve Rust artifact identity for failed-job reruns.
- All application and protocol business sources identical to Build009. Only App/Widget version metadata advances. Intel/Apple Silicon real builds and device tests pending.

# 0.9.9 Build009

- Remove Build008 per-114 forced IDR strategy; keep actual-frame waits, existing timeout, GOP recovery and session isolation.
- Remove EasyConn music fixed 45ms start/resume lead; preserve existing sample-duration pacing, navigation and telephony branches and TCP protections.
- Coalesce initial browser refresh/codec capability, retire stale MSE callbacks, and report actual stall state; no new media clock or buffer. Browser page revision 1.0.19.
- Distinguish diagnostic Bonjour callbacks, report voice nonzero-input local submission counts and interruption state. No new capability, input permission bypass, RTP format or manual raster guess.
- Build008 Intel all 16 jobs succeeded; Build009 Apple/Rust and device acceptance pending.

# 0.9.9 Build008

- Bind CarLife Siri playback and microphone ownership to each negotiated stream; preserve call priority and report native uplink evidence without recording content.
- Generic EasyConn: one native keyframe request on an unsatisfied live pull, within the existing deadline; report rejected GOP admission; preserve genuine mic capabilities.
- CarLife: re-arm existing automatic correction only for changed valid peer dimensions; physical presentation remains unverified.
- Fix macOS symlink path assertion and download available artifacts/complete Job logs while a run is active.
- Build007 Intel IPA/Rust and F04 passed; deployment gate canceled, tool assertion failed. Build008 actual Apple/Rust and device acceptance pending.

# 0.9.9 Build007

- Restore exact upstream CarLink placeholder resources and test vectors; relocate only resource paths.
- Correct all three Apple lipo verification argument orders; merge gh workflow view --yaml fix.
- Automatically verify and compress diagnostic logs into a ZIP beside the launcher, keep IPA separate.
- Build006 Intel Xcode succeeded with Rust disabled; no real Build007 Apple/Rust compile yet.

# 0.9.9 Build006

- CI: isolate preflight, optional Rust, real IPA build and post-build regressions; per-stage timeouts, streaming output, log checkpoints.
- Windows: Chinese seven-menu deployment; independent artifact/raw log/API/job downloads; detect empty archives.
- No media processing changes. Actual macOS/Windows verification pending.

# 0.9.9 Build005

- 删除CarLife PCM/AAC固定25毫秒启动/长间隔恢复等待；保留已有样本发送边界、队列限额及会话隔离。
- Apple/Rust及真机仍待实际验收。

# 0.9.9 Build004

- Read native H.264 presentation dimensions from CoreMedia parameter sets once per format change; use observed geometry in a genuine CarLife INIT reply and retain the announced touch coordinate space until a reply succeeds. No new decoder, clock or rate controller.
- Share the native geometry reader with existing CarLink and automotive EasyConn paths. Real Apple builds and physical-device verification pending.

# 0.9.9 Build003

- CarLife: distinguish unrestricted/absent FPS, report configured native FPS, forward decoder RESET to native keyframe recovery, recognize dynamic FPS requests without false acknowledgement, preserve raw media header timestamps. Native timing and live rate control remain unverified.

# 0.9.9 Build002

- Feed acknowledged EasyConn capture raster and raw FPS to native planning; no provisional report or stale FPS.
- Reuse the bounded foreground correction only for a real mismatch.
- Clarify current protocol descriptions and adapt fresh-repository deployment.
- Apple/Rust/device acceptance remains pending.

# 0.9.9 Build001

- Reset development build sequence.
- Integrate the CarPlay receiver and transport in one app source target; retire legacy provider entry files and binary ABI build modes.
- Pin four uploaded protocol source archives. Localize CarLink source dependencies.
- Preserve vehicle profiles, existing protocol behavior, authentication and third-party licensing.
- Apple build and physical-device acceptance pending.

## Build018
- 移除无麦克风格式试验；明确无车机麦克风时恢复 Build016 实测的完整系统音频回退。CarLife 明确蓝牙传输报告也采用回退；未证实的输出能力不猜测。
- 保留原生音频手动开关、预协商、正常车载双向音频及现有编码/节拍。系统实际路由待验收。

## Build019
- 通用原生亿连：由既有协议引擎独占114回复、无新帧及首次开流检测；取消上层空编码帧额外3秒等待断联，不增加超时或缓存。取消本路径合成本地启动等待画面；真实首帧仍由协议引擎监控。
- 保留Build018音频回退、正常音视频、手动方向、专用车型和真实连接故障处理。CarLife传输节拍/双队列等待后续依据与实测，不盲目改动。
- 修正旧CarLife控制门禁夹具，新增通用亿连空帧分支及启动范围测试。实际Apple与真机验收待执行。

## Build020

- 普通/汽车通用亿连 H.264 原码流改为直接提交协议发送 FIFO，删除上层持久帧排队和二次拉帧搬运；保持6帧、8MiB及媒体代际边界。只在实际闭门/丢失关键帧恢复，不按空拉帧反复请求。专用及兼容转码路径保持。
- 审查 CarLife 时钟、缓存及时间戳；缺少移除缓冲音乐发送时钟的设备证据，本轮不改 CarLife 业务，不变更 Build018 音频回退。Apple、真机待验。
