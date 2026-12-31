# DerPlay 0.9.9 Build277 — CI阻塞修复与历史保护复核

基线 Build276 `395c0c22a87e9ffa32b7dc9450a2fc72d6650bcf`，交接包 SHA256 `627a7e2d7cbf96f83220436d0c12599e61308a402303c49285959b451f53451f`。用户上传 Apple Silicon Full Run 53017474137 Attempt1：Ubuntu 7/7；Mac环境及前三项检查通过，native-corner-mask失败，Xcode/IPA未执行。实际失败是 Build275 合法的原生帧率声明补丁没有登记历史保护测试，并非已证实Apple编译错误。保留原始失败证据。

## CI-FIX-01…10

| 编号 | 状态 | 本次证据 |
|---|---|---|
| CI-FIX-01 | 本地闭环 | 修复 Tools/test_native_corner_mask.py；6个当前精确固定哈希，另保留历史固定哈希反向验证 |
| CI-FIX-02 | 本地闭环 | Git 381e8cfd 的精确 Build275 hunk，逆向恢复旧rawFPS行及Build259退役UI预设；Build255诊断也同时固定当前完整字节 |
| CI-FIX-03 | 本地闭环 | 10种篡改全部拒绝，包括6文件追加、撤销Build275、反转判断、修改注释及诊断字节 |
| CI-FIX-04 | 本地闭环 | 32组真实Swift二进制/info Safe Area与42组物理尺寸声明，未声称真实车机显示 |
| CI-FIX-05 | 部分完成 | 哈希相关测试清单审查；更新历史CarLife/亿连能力反馈静态断言（当前认证、请求/选择分离及INIT成功入队后回调）；7个非Full历史脚本缺清单，在Build276逐一复现，保留失败；其他历史工具未全执行 |
| CI-FIX-06 | 本地闭环 | queue_reason 优先已完成失败步骤；终态保留；未执行Runner分配仍识别平台原因；11组边界；实际上传job/annotation离线重放 capacity→failure，平台原文与时间估算不变 |
| CI-FIX-07 | 定义核对闭环 | workflow、manifest、F04脚本、结果验证器逐字节不变；Rust开启的macOS Full 60，另外Ubuntu 7；22独立、19 F04全部保留 |
| CI-FIX-08 | 待真实CI | Apple Silicon Full未触发；Linux无Apple SDK或已授权远程部署环境 |
| CI-FIX-09 | 待真实CI | Intel Full未触发；不可用本地夹具替代 |
| CI-FIX-10 | 交接闭环 | 本提交、完整Git历史、累计台账、日志及ZIP独立恢复校验 |

## 改动范围

`Tools/test_native_corner_mask.py`、`Tools/test_ci_queue256.py`、`Tools/test_external_video_capability_feedback.py`、`Tools/Windows/derplay_deploy.py`及版本元数据、双语CHANGELOG、本报告。Windows交接目录同步同一部署脚本。6份历史源文件验证5da1165原始Git和Build276当前Git SHA，现行App、Sources、Modules、ProjectionWidget、所有音视频机制、UI、配置、专用车型、CarLink、Build018、Build276事件解析修复全部保持。App Info.plist与Xcode工程仅版本号变更。没有新增原生帧率、码率或画质调整。

## 真实本地执行（Linux）

- 第一批48个脚本，41退出0、7退出1。13个可本地执行的前置脚本（6 portable + 7 macOS前置非Apple环境），22独立协议、6补充脚本均通过。七个历史脚本分别为 `test_memory_upstream_port.py`、`test_ninebot_upstream_port.py`、`test_sound_restart_upstream_port.py`、`test_supporter_upstream_port.py`、`test_ninebot_bms_boundary.py`、`test_recovery36_layout.py`、`test_recovery37_layout.py`，原因是Build276同样缺失历史Upstream/manifest.json或Architecture清单；未修补或删除、不计入现行Full。见baseline-*.log及对应exit。
- 便携F04 16/16退出0；另外3个Apple专属不执行。媒体两脚本退出0，实际FFmpeg H264/H265原始与fMP4/浏览器及CarLife封包解码像素等价；CoreMedia在Linux为明确的测试替身，不能声称Apple实测。通用EC 810帧等价在第一批包含。共66次脚本/门禁执行，59通过、7历史非门禁失败；重复预检/基线复现和独立恢复不计入66。F04日志在提交前候选工作区（明确标记modified），最终仅添加本报告、提交与包装；不将旧HEAD当成Build277正式CI证据。
- 实际上传Run离线重放：macOS `capacity` → `failure`，具体失败门禁显示；排队3秒和执行29秒等原统计不变。没有远程调用。
- 完整Apple Full、Windows系统、真机及正式IPA均待验。FPS专项仍13源码闭环、10部分、6待协议依据、7待实测，原38正式任务和NEXT-01…10不变；继续FPS-30…36必须有真实测量，待Build277两个Full验收。

## 实际后续验收

新目录解压Build277，运行一键部署菜单4、5确认sourceCommit；7触发Apple Silicon Full，6触发Intel Full，保留Rust/CarLink原选项；用菜单3获取实际Run及完整日志ZIP。检查7项Ubuntu和对应Mac门禁（Rust启用60项）、实际Xcode/IPA源提交、22/19、媒体门禁及artifact校验；只有真实CI通过才升级验收状态。无远程推送或自动重复触发。
