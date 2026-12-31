# Build266 — 本机CoreMedia缓冲区直接写入（优化顺序第5项）

基于 Build265 `cc9d6deed6f18f6fadc06008cf1fa80997c1c4f8`。本轮只实施正式优化顺序第5项：本机显示样本准备时，直接把长度前缀和NAL有效载荷写入最终 `CMBlockBuffer`，不再先构造完整中间 `Data` 再复制一次。原38项正式任务完整保留；`VIDEO-02` 仍为部分完成，不因源码阶段优化提前销项。

## 八项优化进度

| 顺序 | 优化任务 | 正式任务 | 状态 |
|---|---|---|---|
| 1 | 浏览器PCM16批量封包 | AUDIO-02 | Build262源码实施及定向回归通过；Apple SDK/真机待验收 |
| 2 | 浏览器视频双份数据及GOP缓存 | VIDEO-02 | Build263源码实施及定向回归通过；Apple SDK/真机待验收 |
| 3 | 重复NAL解析及中间复制 | VIDEO-02 | Build264源码实施及定向回归通过；Apple SDK/真机待验收 |
| 4 | CarLife视频封包精简 | VIDEO-02 | Build265源码实施及完整包字节/解码等价通过；Apple SDK/真机待验收 |
| 5 | 本机CoreMedia缓冲区复制优化 | VIDEO-02 | Build266源码实施及真实码流等价通过；Apple SDK/真机待验收 |
| 6 | 通用亿连导航尾包轮询优化 | AUDIO-02 | 待开发；须证明专用车型隔离 |
| 7 | 实际媒体时序及原生时间戳审查 | VIDEO-03 | 待协议证据 |
| 8 | 音视频延迟、CPU、内存及功耗实测 | PERF-02 | 待实际设备 |

## 源码实现及边界

- `Sources/DerPlayProtocolCore/AnnexB.swift` 新增 `lengthPrefixedSize(of:in:)`，在不创建样本Data的前提下计算精确AVCC/HVCC样本长度，检查NAL范围并对整数累加执行溢出保护。
- 同文件新增 `writeLengthPrefixed(_:in:to:)`，将四字节大端NAL长度及原始NAL内容直接写入调用方提供的连续内存。校验范围、目标容量及空输入；以 `range.lowerBound - data.startIndex` 计算源偏移，支持具有非零起始索引的Data切片。目标内存只在同步调用期间借用，不保存或跨线程持有指针。
- `App/H264Surface.swift` 先按样本长度创建单块 `CMBlockBuffer`，再通过 `CMBlockBufferGetDataPointer` 取得其连续写入地址，调用共享writer直接填充最终CoreMedia内存。删除此前完整长度前缀Data及 `CMBlockBufferReplaceDataBytes` 的第二次全样本复制。若分配、连续指针取得或长度校验失败，继续抛出原有显示路径错误，不提交不完整样本。
- `CMSampleBufferCreateReady` 仍以同一个block为 `dataBuffer`，样本大小、格式描述、显示立即标志、待显示队列字节计数及原有恢复逻辑保持一致。显示PTS仍使用原来的Host Clock；没有引入新时钟或把网络到达时间伪装成原生PTS。
- H264/H265格式描述仍由现有参数集生成；参数集仍独立保留。`AVSampleBufferDisplayLayer`、系统硬件解码/显示、格式切换、IDR恢复、背压FIFO和前后台恢复机制不变。
- 不新增解码器、编码器、视频缓存或发送队列；不修改浏览器、CarLife、亿连、CarLink、专用车型、BMS、Build018音频回退及首页/设置UI。

## 实际测试及限制

- `swiftc -swift-version 5 -warnings-as-errors` 编译生产 `AnnexB.swift` 及其核心依赖通过；`swiftc -parse App/H264Surface.swift` 通过。
- 新增 `Tools/test_coremedia_direct_buffer266.py`：从生产 `H264Surface.swift` 提取实际分配/取指针/直接写入代码块，使用最小内存块API替身编译执行；替身只验证Swift指针及写入逻辑，不声称模拟Apple CoreMedia内部实现或验证Apple SDK导入ABI。
- 对仓库真实H264 Constrained Baseline及H265 Main样本各30个访问单元，直接最终缓冲区字节与旧 `AnnexB.lengthPrefixed` 结果逐字节相同；非零Data索引路径一致；从写入样本重建的H264/H265码流由FFmpeg解码，分别30/30帧像素哈希一致。
- `Tools/test_nal_reuse264.py`、预览格式切换/IDR恢复、ready FIFO/背压、直通审计、Build版本与App/Widget版本一致性检查通过。新增直接缓冲区测试已接入现有 `test_build011_media.py` 媒体门禁，没有新增独立CI Runner。
- 本地 `swift test -j 2` 因Linux环境缺少Apple `CommonCrypto/CommonCryptor.h` 而在C加密目标编译阶段失败；这不是CoreMedia编译结果，也不能替代正式Xcode构建。媒体聚合门禁执行到既有浏览器GOP回归阶段后超时；此前本轮NAL复用及直接缓冲区两项测试已完成并通过。
- 当前环境没有Apple SDK/Xcode，故真实 `CMBlockBufferGetDataPointer`、`CMSampleBufferCreateReady` 的Apple SDK类型检查、iOS设备渲染、硬件解码及内存生命周期压力验收仍待macOS/Xcode和真机。未声称正式Xcode编译通过，未测量实际CPU/内存/延迟收益，未远程推送。

## 下一步

Build267按既定顺序实施第6项：通用亿连导航尾包轮询优化。必须先证明修改只作用于通用亿连路径，并保留专用车型、导航尾包完整发送、TCP写入完成反馈和正常停止顺序。
