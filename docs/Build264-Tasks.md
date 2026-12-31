# Build264 — 复用NAL范围及减少中间复制（优化顺序第3项）

基于 Build263 `b287ff75a27bced20f99bbe59da4efd05344efa2`。本轮只实施第3项；原38项正式任务保留，VIDEO-02仍为部分完成。遵循原生CarPlay优先、兼容直通、仅必要转换；不新增解码器、不新增媒体缓存或队列、不改变现有协议检查、画质、编码、分辨率、帧率及时间戳。

| 顺序 | 优化任务 | 正式任务 | 状态 |
|---|---|---|---|
| 1 | 浏览器PCM16批量封包 | AUDIO-02 | Build262源码实施及回归通过；Apple SDK/真机待验收 |
| 2 | 浏览器视频双份数据及GOP缓存 | VIDEO-02 | Build263源码实施及Build264回归通过；Apple SDK/真机待验收 |
| 3 | 重复NAL解析及中间复制 | VIDEO-02 | Build264源码实施、范围及真实码流等价测试通过；Apple SDK/真机待验收 |
| 4 | CarLife视频封包精简 | VIDEO-02 | 下一项，审查最终封包、参数集拼接和实际写入；保留当前/旧版规则 |
| 5 | 本机CoreMedia缓冲区复制优化 | VIDEO-02 | 待Apple SDK验证 |
| 6 | 通用亿连导航尾包轮询优化 | AUDIO-02 | 待开发；须证明专用车型隔离 |
| 7 | 实际媒体时序及原生时间戳审查 | VIDEO-03 | 待协议证据 |
| 8 | 音视频延迟、CPU、内存及功耗实测 | PERF-02 | 待实际设备 |

## 实际源码与保护范围

- ReceiverVideoSourceAdapter原本已为识别关键帧扫描Annex-B。现保留同一次扫描产生的不可变NAL范围，附于同一ProjectionVideoFrame；旧4参数构造器保持可用，新增可选内存元数据不是协议字段。NativeReceiver把该范围送到现有本机预览、浏览器、CarLife和明确的通用亿连路线，主/副屏切换分别按所选实际数据重新计算，绝不复用其他帧范围；既有外部画面切换关键帧提示语义保持。本机UI文件仅改两行回调参数，不修改界面设计。
- AnnexB.unitRanges(in:reusing:)只接受可信内部扫描对同一不可变Data提供的范围；复用时检查AU大小、边界、顺序、原始3/4字节起始码、完整尾部，支持Data非零索引。不重新扫描NAL正文；缺失/不一致时执行原完整扫描并保留错误处理。它不是供不可信外部范围使用的解析器。
- H264Surface改为直接以范围构造长度前缀样本，参数集独立复制，关键帧和图像类型在同次遍历中判定；保留CoreMedia块分配、复制、系统时钟、格式切换及显示恢复。第5项尚未实施。
- Browser沿用Build263单份GOP，只复用源范围、同循环判定图像类型，保留Raw按需转换、WebCodecs/MSE、参数集切换、容量/时限/背压/重连。
- CarLife在原有有界入口队列携带范围，参数集独立复制，图像NAL用同步只读Data slice，避免显式独立NAL副本，最终Session.video封包、legacy/current参数集和IDR规则、TCP写入和恢复不变。第4项尚未实施。
- GenericEasyConnH264Relay只在usePeerRateEvidence通用路径采用范围及Data slice，仍执行Profile、画布、NAL类型、真实/手动FPS、兼容回退、单FIFO和连接代际检查。专用/legacy原有独立NAL解析保留。汽车专有adapter、解码回退链路未改；CarLink业务、车型专用文件、BMS、Build018系统音频回退、UI设计未改。范围只随既有访问单元生命周期持有，GOP与最终发送/解码缓存不保留范围，不增加媒体有效载荷缓存；不是零复制。Data slice内部是否实际复制依赖Foundation实现，收益待真机测量。

## 本轮测试与边界

本地Linux：原生适配/未知PTS、实际路由夹具（通用范围传递及专用/CarLink隔离）、新增本机NAL样本准备（真实H264/H265各30图像，非零索引、混合起始码、所有NAL类型、非法/空/超限范围、旧算法字节及关键帧/图像标志/参数集等价）、预览格式恢复及ready FIFO、浏览器生命周期及PCM16回归、单份GOP四组编码三输出144/144像素比较、通用亿连Baseline/Main/High 270/270像素比较与legacy/Profile/画布/FPS/单FIFO隔离、CarLife current/legacy各12初始及6恢复帧像素等价与音频协商、AVC/HEVC浏览器格式测试、原media gate（真实码流24/30/57/59/60 FPS时间间隔及像素等价）、版本夹具、Swift语法、Git差异检查。测试脚本退出码及完整日志见Evidence/Build264。初次路由测试因旧夹具文件路径、预览测试因旧遥测替身缺失、CarLife音频静态门禁因旧变量名失败，按实际新接口/旧行为更新夹具并复测通过；保留原失败记录，不删除测试覆盖。原媒体门禁接入新test_nal_reuse264.py，未新增Runner或改变CI门禁数量。

Linux无Apple SDK，CoreMedia/AVFoundation/网络部分测试为录制夹具或抽取实际源码，不能等同完整iOS构建、真实车机或Windows验收。浏览器Raw/WebCodecs样本/fMP4使用FFmpeg实际解码等价；Chromium实际MSE情况见本轮AVC/HEVC日志，HEVC/WebCodecs支持不虚报。未测量真实CPU/内存/功耗/延迟，未执行远程推送。下一开发版本Build265优先第4项CarLife视频封包精简。
