# Build263 — 浏览器单份视频码流及GOP缓存（优化顺序第2项）

基于 Build262 `be1b29e0cb77afa8bc998a4f482f6ef3749a77f0`。仅实施第2项；原38项正式任务保留，VIDEO-02 仍为部分完成，不因源码阶段成果提前销项。

| 顺序 | 优化任务 | 正式任务 | 状态 |
|---|---|---|---|
| 1 | 浏览器PCM16批量封包 | AUDIO-02 | Build262源码实施及本轮回归通过；Apple SDK/真机待验收 |
| 2 | 浏览器视频双份数据及GOP缓存 | VIDEO-02 | Build263源码实施；真实AVC/HEVC定向测试及H264 Chromium MSE通过；Apple SDK/真机待验收 |
| 3 | 重复NAL解析及中间复制 | VIDEO-02 | 下一项，待开发 |
| 4 | CarLife视频封包精简 | VIDEO-02 | 待开发 |
| 5 | 本机CoreMedia缓冲区复制优化 | VIDEO-02 | 待Apple SDK验证 |
| 6 | 通用亿连导航尾包轮询优化 | AUDIO-02 | 待开发；须证明专用车型隔离 |
| 7 | 实际媒体时序及原生时间戳审查 | VIDEO-03 | 待协议证据 |
| 8 | 音视频延迟、CPU、内存及功耗实测 | PERF-02 | 待实际设备 |

`VideoOutputServer.Frame` 只保存原有四字节长度前缀样本、关键帧标志、到达时间和画面统计元数据。GOP按样本字节计数，12 MiB等同旧24 MiB双份有效载荷的淘汰边界，不增加保留帧数或延迟。Raw实际通过准入后才COW替换NAL长度为四字节起始码，长度校验失败丢弃；同一实时分发轮次复用临时Raw，回放按帧临时构造，不在GOP保留。WebCodecs/MSE仍用原样本；Raw仍按原规则发送参数集。未更改原生编码、画质、分辨率、帧率、时间戳、关键帧、重连、网络背压或协议格式。不是零复制，50%仅为相同GOP有效载荷的减少，不是App总内存降幅。Raw-only需要额外COW；真实CPU、内存、功耗待测量。

新增 `Tools/test_browser_single_gop263.py` 编译生产Frame/append/cache/replay/deliver代码和真实ViewerOutputFlow，网络替代为记录夹具；Linux CoreMedia尺寸查询替代为nil。真实libx264 Baseline/High及libx265 Main/Main10各12帧，Raw/WebCodecs样本重建/MSE fMP4分别解码像素哈希与原始一致（144/144）；覆盖混合客户端、晚加入回放、WebCodecs及被背压拒绝的Raw不生成Raw副本、下一IDR恢复、缓存上限/淘汰、非法长度。原AVC/HEVC测试夹具更新为实际Frame及现有遥测声明；Chromium H264 MSE真实播放通过；环境不支持HEVC及WebCodecs实际解码，仅验证HEVC不支持兼容路径和FFmpeg像素等价。原媒体门禁保留并调用新测试；CI模式仅在libx265不存在时明确跳过两组HEVC编码生成测试，本地默认严格全组，实际CI尚未执行。原PCM16、App/Widget版本夹具、Swift语法和Git差异检查通过。

首次并行编译未获得完成退出码（既有FragmentedMP4.matrix长Data连加表达式耗时），改为9个UInt32逐项append等价36字节，复测通过。Linux无Apple SDK，未执行正式Xcode、实际IPA、真机、真实Windows CMD或远程推送。UI、CarLink、两轮车专用车型、BMS、Build018回退全部保护；下一轮Build264先进行第3项重复NAL解析及中间复制审计优化。
