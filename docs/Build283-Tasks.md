# Build283 — 原生玻璃卡片连续展开、上下对称及收藏统一

基线 Build282 `823d12737a7153a72210f2bbb1406f85323ec7b9`。用户授权：采纳 Clear → Regular 原生动态过渡方案，顶部距离与现有卡片底部实际距离一致，配置收藏同步使用同一展开效果，完整打包。未开展其他待办开发。

| 专项 ID | 实际实施 | 状态 |
|---|---|---|
| GLASS-283-01 | iOS 26+ 原始单 `UIVisualEffectView`，默认收起 Clear、展开 Regular；已选择 Regular 时不重复替换；统一32pt连续圆角。420ms/0.88弹簧内同步几何和原生 effect，关闭时反向，不用玻璃整体透明度模拟。保留旧SDK/旧iOS系统模糊、降低透明度及增强对比度不透明回退。 | 源码及静态验证通过，实际UIKit渲染待验 |
| GLASS-283-02 | 计算实际外框底距 = bounds.maxY - card.maxY；展开顶距取相同底距，至少保留顶部安全区+8pt；空间不足不强行展开。底部控制槽、进度线和左右按钮位置不变。旋转及根布局重算。 | Swift实际几何方法6060新增插值状态及505既有状态通过，真机待验 |
| GLASS-283-03 | 点击进度线上方模式/参数文字的收藏入口迁移至同一 `ConnectionControlLayer` 和嵌入导航；关闭、拖拽、设置根切换及子页面共用原卡片。收藏原存储/数据格式/保存/复制/删除/恢复及安全检查不改。关闭收藏保留原仅更新收藏显示行为。 | 本地收藏模型和路由静态检查通过，UIKit导航/弹窗待验 |
| GLASS-283-04 | 单可逆 `UIViewPropertyAnimator` 同步菜单内容、几何与玻璃effect；下拉暂停并scrub同一动画，反向继续；降低动态效果直接到端点；布局、键盘和播放按钮保护保留。 | 源码/语法通过，真机逐帧及中断测试待验 |
| CI-282-01 | Build282 Full Run53075174777 中的旧相邻行断言改为通用路径内四个配置项及专用默认值验证；不改生产媒体代码、不删门禁。 | 本地完整媒体脚本通过，实际Apple Full待复测 |

## 实际本地验证

11/11执行目标退出0：home-glass-dock（含8050弹性布局、4096 RGB夹具、505旧几何+6060新几何、触摸和统一路由）、connection-settings-layout（含1000次设置事务）、connection-profiles（76模式684断言及收藏库）、startup-progress-wiring、home-root-rotation、home-safe-area-preview、derplay-build-version、native-corner-mask、audio-capability-admission、video-media-pipeline（含实际Swift fMP4、FFmpeg解码像素、通用/专用断言及原有子测试）、三个生产Swift文件语法解析。日志随包 Evidence/Build283-tests。版本测试生成的临时合成IPA仅为测试夹具，不是正式应用，不交付。

## 保护及验收边界

生产改动仅为首页/设置/收藏表现层和Build版本；CarLink、两轮车专用车型、BMS、CarPlay原生声明、音视频、网络、HID和协议源码不改；CI工作流不改、不推送远程。用户上传日志中其它音视频问题不属于本轮授权范围，未处理。Linux没有Apple SDK，未执行Xcode正式编译或实际iOS光学效果；不能宣称完全消除闪烁。Build282实际Run/IPA仍是历史证据，Build283无正式IPA。

真机验收：三个入口分别展开/关闭及快速反向、下拉完成/取消；普通与紧凑横竖屏检查外框顶底间距及安全区；Clear/Regular偏好、深浅色、降低透明度/增强对比度/减弱动态效果；收藏新建/改名/复制/删除/恢复及确认弹窗、子页/键盘；底部三按钮及进度条固定，启动/停止/刷新与现有媒体无回退。Apple Silicon Full及Intel Full、Windows实际运行仍待用户执行。
