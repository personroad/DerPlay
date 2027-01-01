# Build291 — Build290 Full 前置门禁修复
基线 a6fd82b39e499455d6e19b53d5fe5f38474982a4；实际 Run 53145647273 attempt1，Xcode 26.6 (17F113), Swift 6.3.3。Ubuntu 七项预检和 output-picture-telemetry 通过；home-glass-dock 在 line305 旧裁切调用签名断言失败，未进入 Xcode 正式编译，无 IPA。
修复：更新断言至实际 previewSize 参数调用，增加主页尺寸采集及 picker 参数传递断言。保留原门禁，不改生产业务 Swift 代码；App/Widget 版本递增291。
本地首次修正后 home-glass-dock 退出0；追加两条断言由 crop 专项独立验证，crop 专项 Swift5/6 共46400组退出0。追加断言后的并行完整复测及版本脚本超时中断，保留部分日志，不计为通过；版本脚本合成 IPA 仅夹具，不是正式 IPA。Apple Full、真机未验证。
Build290 已知的运行中互联模式设置项目及编辑作用域同步仍未完成；OEM 遮罩及其余累计修改保留。原38项正式任务及历史台账不变。不远程推送。
