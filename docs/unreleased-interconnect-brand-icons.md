# 未发布 UI 修复：互联模式品牌图标
基线 0a1763c6084175ca44b6588f179b8953722aeba4（0.0.1 Build47）。用户要求亿连和 CarLink 的互联模式图标与原版一致。
- CarLink 入口改为原版 `DerPlayBrandCarlink`，不再落入通用 display 图标。
- 三个通用亿连实验档及汽车亿连档统一优先使用原版 `DerPlayBrandEasyConnection`（原先已有该映射）。
- 两个 imageset 的 PNG、Contents.json 均与 R518 原始 ZIP 字节一致；SettingsIcon 的品牌绘制分支与 R518 完全一致。保留白底、灰边、32pt 圆角图标及原图色彩，不重绘资源。
- 只修改互联模式图标分派，不改车型品牌、菜单顺序、功能、参数或上游设置。
- 源码针对性核查与修改文件 Swift 语法解析通过。Apple 完整编译、真机显示尚未验证；不新增版本、不发布。
