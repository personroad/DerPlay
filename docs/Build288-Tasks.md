# Build288 — Build287 Apple Swift 并发编译修复

基线 Build287 `41599aa83db592c581e51c5d63b4377bbc2fbda7`。真实 Apple Silicon Full Run `53100013463` Attempt 1、Xcode 26.6 / Apple Swift 6.3.3；Ubuntu 七项预检通过，正式 xcodebuild exit 65，未生成 IPA，后续 Full 验收未执行完毕。

| 专项 | 实施与证据 | 状态 |
|---|---|---|
| CI-288-01 | DerPlayGlassUI.swift 中两条同源编译错误：局部 mix 同步调用继承 @MainActor 的 channel。将纯 RGB 算术抽取成显式 nonisolated 静态函数；UIColor 构造及 UI 仍保留 @MainActor。10款主题、70色阶及所有视觉参数不变。 | 本地语义通过，Apple Full 待复测 |
| CI-288-02 | 强化现有 home-glass-dock 下的主题测试，抽取真实生产实现并保留 @MainActor 上下文；Swift 5/6 语言模式 strict-concurrency=complete、warnings-as-errors 编译并运行，验证非隔离调用与每一色阶原公式一致。 | 本地 Swift 6.2.1 Linux 两模式通过 |

原 Run 还报告 NativeReceiver.swift:553 非 Sendable 回调转换、ReceiverViewController.swift:7919 废弃 showsRouteButton 两条警告；均不是此次失败原因，继续保留 CLEAN-61/62 待审查，不猜测修改。Build287 所有菜单/主题/拖动/图标/日志/二维码改动、原38项正式任务及稳定性历史继续保留。没有修改音视频协议、CarLink、专用车型、BMS、CI 工作流或玻璃视觉参数。未远程推送。Linux 无 Apple SDK；Apple Swift 6.3.3 正式编译、Intel Full、完整媒体门禁及真机未执行，不能视为正式构建已通过。
