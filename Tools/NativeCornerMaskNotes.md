> **Build252 已撤销实验。以下仅为 Build025/251 历史记录，不是当前行为或开发建议。**
> 现行协议恢复至 5da1165；新的回归门禁见 test_native_corner_mask.py。

# Build025 · BalancedArtworkCorners (UI-01, UI-03–17)

基线 5da1165；UI-02取消；原38项任务不改。

## 协议证据与范围
- Apple WWDC23 https://developer.apple.com/videos/play/wwdc2023/10150/ 确认 iPhone 提供 corner blending mask，接收端用于去除黑三角；不能与 safe-area 外绘制一起使用。Apple 公开演讲没有给出完整 wire schema 或通用 cornerRadius 参数。
- 第三方 OCBM 公开实机记录：https://github.com/lvalen91/ocbm/blob/main/docs/carplay/06_AV_PIPELINE.md （cornerMasks 章节）报告了开启协商后全矩形源画面、初始 SETUP `enabledFeatures`、主显示 `cornerMasks`、省略该显示的 `safeArea`、type-110 SETUP `topLeftCornerMask` PNG。它不是 Apple 官方规范，也不是 DerPlay 实机验收；本实验仅以其可核实的观察为依据。未引入未证实的 radius 字段。
- 默认开关 ON：原有 iPhone 画面（原生圆角）及协议行为不变。OFF：仅下次新会话尝试原生矩形；各输出模式、local/browser、导入预设独立保存。当前不支持远程iPad接收模式（禁用操作）。只有最终完整画布、无显式/测量 Safe Area、无副屏，且实际序列化 Safe Area 等于完整画布、drawOutside=true、只有一个主显示，同时 peer 在已验证的初始 SETUP 提供 cornerMasks 时才启用。已在同一加密控制会话发送原始 /info 则不再切换声明；同会话重新 SETUP 必须保留既有协商或重连。只改变两处声明：SETUP enabledFeatures 和 /info 主显示 cornerMasks + 移除冗余全画布 safeArea；其余 plist 字段（音频、HID等）保持。
- 成功 type-110 SETUP 后接收/有界检查原始 PNG（≤256 KiB，单帧正方形≤512px，实际 ImageIO 解码）；只保留会话内数据、记录尺寸，不保存到磁盘，不将遮罩应用于外部输出，流/会话结束清除。未实现运行时遮罩更新与精确透明度合成。关闭圆角的全铺满效果仍待本机验证；开关 ON 或受保护 Safe Area 的原始黑角仍可能存在，不应承诺无黑角。若实验连接异常，重新打开开关并重连。
- 首页圆角继续使用原有测量校准保守半径，以相同圆形曲线、计划/实际几何统一待机照片、视频遮罩、阴影；不提高到会切除真实内容的固定22pt。未修改视频 raster、aspect fit、解码、HID、音频、BMS、CarLink和iAP2。原生遮罩尚未用于首页逐像素合成；UI-03部分完成、UI-07仍需真机/后续合成。

## 背景
8×8二维区域取色，线性sRGB亮度和全局自适应目标曝光、局部亮度差限制±0.035，色相保持的色域压缩，256×256有界模糊色场。只抽象色场铺满UI，不拉伸照片或视频；有效图片完全禁用旧纵向深红梯度及额外上下黑层。自定义和iAP2封面共用算法，失败保持中性不透明背景；无图保留原深红。既有0.8秒不透明双表面交叉渐变、快速更新合并、暂停保留、会话清除、自定义照片及去重保持。

## 验证
`Tools/test_native_corner_mask.py` 编译真实 Foundation plist policy，并验证几何拒绝、仅预期字段变化及幂等性。`Tools/test_home_glass_dock.py` 编译真实 Swift 色彩算术，4096 RGB fixtures、黑白/冷暖混合、顺序不变性及 malformed；现有模型/门禁保留。`Tools/test_preview_corner_fit.py` 保留实际生产半径的原有截图边界样本与1009几何用例。Linux没有Apple SDK，正式Xcode类型检查/构建、ImageIO/UIView真实渲染、协议实机均待验证。
