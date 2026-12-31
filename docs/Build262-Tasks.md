# Build262 — 浏览器连续 PCM16 批量封包（优化顺序第1项）

基于 Build261 `bdf66699236601539dcace6850d27eb42b6b9e7b`。用户确认底层优化顺序，按独立可验证改动逐步实施。本轮仅实施第1项；原38项正式任务状态不提前销项，AUDIO-02 仍为部分完成。

| 顺序 | 优化事项 | 正式任务 | 本轮状态 |
|---|---|---|---|
| 1 | 浏览器PCM16批量封包 | AUDIO-02 | 源码实施、Swift字节等价测试通过；Apple SDK及真机待验收 |
| 2 | 浏览器视频双份数据及GOP缓存 | VIDEO-02 | 待开发 |
| 3 | 重复NAL解析及中间复制 | VIDEO-02 | 待开发 |
| 4 | CarLife视频封包精简 | VIDEO-02 | 待开发 |
| 5 | 本机CoreMedia缓冲区复制优化 | VIDEO-02 | 待Apple SDK验证 |
| 6 | 通用亿连导航尾包轮询优化 | AUDIO-02 | 待开发；须证明专用车型隔离 |
| 7 | 实际媒体时序及原生时间戳审查 | VIDEO-03 | 待协议证据 |
| 8 | 音视频延迟、CPU、内存及功耗实测 | PERF-02 | 待实际设备 |

`VideoOutputServer.appendAudio` 在已有参数校验、音频订阅票据及15字节协议头之后，调用 `BrowserPCM16.copyContiguous`；仅小端本机连续交错Int16（单/双声道）或连续单声道平面、stride正确且目标范围足够时，一次复制到最终Data的payload。其它情况仍走原逐样本路径（含平面双声道及Float32量化）。不修改原协议头、时间戳、采样率、声道、音量、订阅生命周期、背压、250ms截止或后续WebSocket发送。此优化减少逐样本操作，不是零复制，也未测得真机性能收益。

定向测试：`test_browser_native_pcm_path.py` 扩展实际生产Swift helper，覆盖全65,536种Int16值/声道、1/17/4096帧、单声道平面/交错、双声道交错、奇数payload偏移及头尾哨兵、拒绝非法布局/越界不写；首次新增测试夹具flatMap表达式Swift类型检查超时，拆为显式循环后通过。原浏览器音频协商、Build018系统回退、版本夹具、Swift语法解析及git diff --check通过。Linux未执行Apple AVAudioPCMBuffer集成、Xcode、真实IPA、Windows CMD或真机。原浏览器音频门禁继续执行扩展后的测试脚本。未推送远程。

保护UI、CarLink、两轮车专用车型、BMS、Build018回退；遵循原生CarPlay优先、兼容直通、仅必要转换，不恢复取消方向。后续首先处理第2项。完整历史任务和审计报告见交接包。
