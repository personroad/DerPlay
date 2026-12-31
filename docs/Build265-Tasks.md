# Build265 — CarLife视频封包精简（优化顺序第4项）

基于 Build264 `8f99269349a994381d0866de7962e3a70bebfa8a`。只实施第4项，原38项正式任务完整保留，VIDEO-02仍为部分完成。原生CarPlay优先、兼容直通、仅必要转换；不修改原生协商、编码、画质、分辨率、帧率、时间戳、现有UI设计、CarLink、专用车型、BMS或Build018音频回退。

| 顺序 | 优化任务 | 正式任务 | 状态 |
|---|---|---|---|
| 1 | 浏览器PCM16批量封包 | AUDIO-02 | Build262源码实施；Apple SDK/真机待验收 |
| 2 | 浏览器视频双份数据及GOP缓存 | VIDEO-02 | Build263源码实施；Apple SDK/真机待验收 |
| 3 | 重复NAL解析及中间复制 | VIDEO-02 | Build264源码实施；Apple SDK/真机待验收 |
| 4 | CarLife视频封包精简 | VIDEO-02 | Build265源码实施、完整协议包字节及真实码流像素等价通过；Apple SDK/真机待验收 |
| 5 | 本机CoreMedia缓冲区复制优化 | VIDEO-02 | 下一项；需Apple SDK验证，保留生命周期及原生显示机制 |
| 6 | 通用亿连导航尾包轮询优化 | AUDIO-02 | 待开发；须证明专用车型隔离 |
| 7 | 实际媒体时序及原生时间戳审查 | VIDEO-03 | 待协议证据 |
| 8 | 音视频延迟、CPU、内存及功耗实测 | PERF-02 | 待实际设备 |

## 源码实现及边界

- CarLife Session.video保持原有等待关键帧、源年龄、最老待写时间、pendingBytes、draining、byteLimit等准入门禁。SPS/PPS独立数组及原图像ArraySlice取代参数集与画面数组拼接、legacy IDR尾数组复制；选择顺序、无IDR回退、旧版参数集发送状态和图像遥测判断保持原义。
- CarLifeFraming共用原协议头构造（8/12字节、长度、ID、timestamp不变），未启用内容加密的视频在已计算长度并通过准入后，直接向最终12字节协议头之后追加起始码及NAL切片；不构造完整Annex-B临时载荷，不新增媒体缓存或队列。仍有必要的Data分配和复制，并非零复制。
- 已协商并激活内容加密的会话继续构造连续Annex-B载荷并通过原send/crypto.transform/encode；CommonCrypto、AES算法及填充、认证状态未修改。不跳过加密，不改协议。普通命令、音频等仍沿用同一原有encode逻辑。既有视频时间戳0回退不变，不将本机时间冒充原生PTS。
- Link.write、NWConnection.send、真实contentProcessed回调、pendingBytes、progressAt、lastSent、代际检查及写失败处理保留；视频只在实际写入成功回调更新遥测。无改变TCP发送分片、缓冲上限、RESET、参数集切换或关键帧请求时序。

## 实际测试

Linux实际Swift源码抽取编译、FFmpeg真实libx264 Baseline/Main各12帧。Current/Legacy各12初始及6恢复帧，36/36完整线上协议包与独立Build264选择及封包规则逐字节等价，36/36解码像素哈希一致。覆盖RESET、格式变更、旧写入积压、年龄门禁、恢复IDR、拒绝H265、激活加密时调用原transform（非AES的记录替身）、加密失败、延迟/失败写回调。112组NAL组合/切片及协议头等价、7个通道、非法长度及16位长度边界。现有CarLife视频CI门禁调用边界测试，不新增Runner。CarLife音频、特性顺序、几何、编码证据、协商退役、Build018音频回退、版本、直通审查、Swift语法及Git diff检查通过。音频门禁首次因旧发送名称失败、第二次因旧夹具缺少封包接口失败，更新为实际sendVideo及Framing并复测通过，保留失败日志。Linux无Apple SDK，网络、加密及音频部分为记录夹具，不能等同真实车机、真实CommonCrypto或Windows环境验收；未测量性能提升，未执行正式Xcode编译或远程推送。
