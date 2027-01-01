# Build282 — Wi-Fi 状态、设置入口及 Build281 Apple Full 阻塞修复

基线 Build281 `9c29765403c4e628f837c775a6005bbb4b6539ee`。本轮限定设置状态及测试夹具；原生媒体、亿连触摸及卡片展开生产逻辑不改。

| 任务 | 实际结果 |
|---|---|
| UI-15 Wi-Fi 待应用状态 | 修复通用 Optional 查询：缺失条目不再误判为显式 nil；保留真正的 nil 修改。实际生产 Swift 对照：旧版 nil，新版 Optional(saved network)。取消/应用/回退测试通过。 |
| UI-16 删除连接设置的软件设置入口 | 移除重复入口，保留主页左侧通用设置及右侧连接设置。静态回归通过。 |
| UI-17 车辆设置命名 | 入口及子页面改为车辆设置；名称输入字段和车辆图标功能保留，既有本地化 Vehicle Settings。静态回归通过。 |
| CI-281-01 Apple Silicon Full 阻塞 | 实际 Run53072600147，Ubuntu 7/7 通过，macOS 首页液态玻璃检查失败；Swift 几何提取夹具 CGRect 类型不可用及类型推断超时。显式条件导入 CoreGraphics、CGFloat 尺寸和分离断言，保留505状态/触摸测试。Linux 复测通过；Apple SDK 未复测。 |

本地11个执行目标全部通过：settings-refresh、connection-settings-layout、startup-progress-wiring、shared-card-touch、pending-vehicle-title、connection-profiles、home-glass-dock、build-version、native-corner-mask、audio-capability-admission、Swift语法检查。原始 Apple CI 日志与前后对照保留。Wi-Fi 显示的是保存的配置及待应用状态，不声称当前 OS 网络已连接。用户截图不含版本身份，上传的281 Full未进入IPA编译，不能据此确认安装的构建。没有改动 CI 工作流、没有删除任何门禁、没有远程推送。Build281实际 UIKit 展开和亿连车机触摸仍待真机验收，未解决的历史任务完整继承。
