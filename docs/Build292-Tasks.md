# Build292 — Apple Full 几何夹具兼容修复及无日志交付

基线 Build291 `df87d4ad922e0d95a7b3536feae326e9bc4d2a71`。实际 Run 53147020201 attempt2，结论 failure；继承 attempt1 的 Ubuntu 七项预检通过，output-picture-telemetry 通过，home-glass-dock 中 test_build281_shared_card_touch.py 的 Swift 边缘手势夹具无法解析完整 CGRect/CGPoint API（仅 import Foundation），未进入正式 Xcode 编译，无 IPA。

修复：在边缘手势、裁切及主题/Wi-Fi 几何夹具中增加条件导入 CoreGraphics，Apple 平台显式导入、Linux 保留 Foundation 几何支持。未删除或降低任何断言或 CI 门禁，生产 Swift 不改，App/Widget 版本递增292。实际 Apple SDK 复测待执行。

本地 Linux Swift 6.2.1：test_build281_shared_card_touch.py、test_home_glass_dock.py（含嵌套手势、主题、Wi-Fi 回归）、test_pending289_home_crop.py（Swift5/6 共46400）、test_derplay_build_version.py 均退出0；其中手势5042、主页22630、颜色4096、透明度2525、动画6060等模型通过。版本脚本合成 IPA 仅测试夹具。无正式 IPA、未运行 Apple Full、真机或全量CI。

交付规则：用户要求后续不附带日志。新包移除独立编译/设备/测试原始日志、日志压缩包及运行过程记录；保留源码及完整 Git 历史、历史任务/交接文档、源码差异、测试摘要、Windows 工具及校验。历史文档中的日志位置是历史引用，相关原始证据不再随包；旧包未修改。未推送远程。运行中切换互联模式后的设置项目/编辑作用域同步依然未完成，OEM 及其他累计功能不改。原38项正式任务保留。
