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
