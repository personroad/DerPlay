# Build293 — 修复 UIKit 富文本列表编译错误

基线 Build292 `ae7565baf0e20f49325fd40e47f08dff6812e639`。实际 Apple Silicon Full Run 53148957125 attempt2 失败。继承 attempt1 的 Ubuntu 七项预检通过，Rust/CarLink 及首页、收藏、语义等前置测试通过，正式 Xcode 26.6 (17F113)、Apple Swift 6.3.3 编译退出65（103.37秒），无 IPA。两处错误 SettingsUI.swift:865/885：UIListContentConfiguration 无 attributedSecondaryText 成员；另有 showsRouteButton 废弃警告，不属本轮修复。

修复：普通菜单继续使用原生 UIListContentConfiguration；仅已有富文本收藏和宽松使用说明条目在原生 UITableViewCell 内容区使用 UILabel.attributedText 与自适应 UIStackView，保留字号层次、颜色、行距、28pt图标、原有选择/跳转、分组表面和辅助功能。动态字体变化沿用页面 trait 重载以重建富文本。未改收藏存储/快照、主题、手势、OEM图标、媒体及协议。强化原有收藏 CI 门禁和裁切专项源码断言，禁止再次使用该不存在的成员，未删除门禁。App/Widget 版本递增293。

本地 Linux Swift 6.2.1：test_connection_profiles.py（76模式684断言及新增富文本源码断言）、test_connection_settings_layout.py（1000次事务）、test_pending289_home_crop.py（46400裁切模型）、test_home_glass_dock.py（22630布局、5042手势等）、test_derplay_build_version.py 均通过；首次并行执行外层超时未获取后两项退出码，后两项独立复测均退出0。Swift 语法解析及 git diff --check 通过。Linux 不具备 Apple UIKit SDK，未执行真实 UIKit 类型检查或渲染；Apple Full、真机以及全量CI仍待验证。版本测试合成 IPA 仅为夹具，不交付。

遵守用户无日志交付要求：不附独立编译、设备、测试原始日志或日志ZIP，保留任务与交接摘要、完整源码、Git历史、校验及Windows工具。原38项正式任务保留。运行中切换互联模式的设置项目及编辑作用域同步仍未完成，不属本轮修复。未远程推送。
