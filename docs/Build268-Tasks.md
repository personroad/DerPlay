# Build268 — 实际媒体时序及原生时间戳审查（优化顺序第7项）

基于 Build267 `ab620b0b5b4dd87607358b0426d20c1f34ec1c81`，本轮审查四种通用输出真实时序并修复一项有源码证据的浏览器入队时间丢失。原38项正式任务完整保留，VIDEO-03仍为部分完成；不宣称原生视频PTS、跨设备同步或实车性能已闭环。

## 八项优化进度

| 顺序 | 优化任务 | 正式任务 | 状态 |
|---|---|---|---|
| 1 | 浏览器PCM16批量封包 | AUDIO-02 | Build262源码实施及定向回归通过；Apple SDK/真机待验收 |
| 2 | 浏览器视频双份数据及GOP缓存 | VIDEO-02 | Build263源码实施及定向回归通过；Apple SDK/真机待验收 |
| 3 | 重复NAL解析及中间复制 | VIDEO-02 | Build264源码实施及定向回归通过；Apple SDK/真机待验收 |
| 4 | CarLife视频封包精简 | VIDEO-02 | Build265源码实施及完整协议包/像素等价通过；Apple SDK/真机待验收 |
| 5 | 本机CoreMedia缓冲区复制优化 | VIDEO-02 | Build266源码实施及真实码流等价通过；Apple SDK/真机待验收 |
| 6 | 通用亿连导航尾包轮询优化 | AUDIO-02 | Build267源码实施及定向Swift端到端回归通过；Apple SDK/真机待验收 |
| 7 | 实际媒体时序及原生时间戳审查 | VIDEO-03 | Build268静态审查、浏览器本地入队时间修复及定向回归完成；原生PTS/真实时钟映射及设备同步待证据 |
| 8 | 音视频延迟、CPU、内存及功耗实测 | PERF-02 | 待实际设备；下一项 |

## 真实源码证据及决策

| 边界 | 源码位置与已证实语义 | 本轮决定 |
|---|---|---|
| CarPlay视频 | `Sources/DerPlayProtocolCore/ScreenStream.swift`：128字节记录头；type 0认证解密完整头和画面，type 1配置，其他记录忽略；返回Annex-B `[Data]`，未解析经过验证的原生PTS | 保留现状；未知字段不可猜测，不能将记录头认证等同于已知时钟语义 |
| 视频源适配 | `CarPlayMediaSession.swift` 的视频回调传递Data/codec；`ReceiverVideoSourceAdapter.swift` 输出 `presentationTimeNanoseconds: nil`；另一路外部画面路由亦为nil | 保持nil；不将本地到达时间写入原生PTS字段 |
| CarPlay音频 | `Sources/DerPlayProtocolCore/AudioStream.swift`：认证RTP头第4至11字节，读取第4字节开始的大端UInt32 timestamp；`CarPlayAudio.swift` 按有符号模32位差拒绝重复/迟到包；上行以实际frames推进 | 保留真实RTP样本计数和既有认证、排序、回绕策略 |
| CarPlay对时反馈 | `CarPlayMediaSession.feedback()`、`MediaTiming.timestamp()`、`CarPlayAudio.feedback`：已存在独立对时通道及本机渲染sampleTime反馈；不提供此视频记录的已证实PTS映射 | 保留，不把反馈NTP强行用于全部输出 |
| 本机 | `App/H264Surface.swift`：Host Clock PTS、DTS invalid及DisplayImmediately；`CarPlayAudio.swift` AVAudioEngine播放并从player渲染位置计算反馈 | 本机播放/显示时钟，不是发送端PTS；保护Build266最终缓冲区和Build018回退 |
| 浏览器视频 | `VideoOutputServer.swift`：WebCodecs帧头带本地微秒stamp，带audioClock的MSE帧头同样带stamp；fMP4 decodeTime仍按现有fps及sampleDuration递增 | 修复本地浏览器输出入口stamp被队列处理时间覆盖；不改变fMP4时基和协商帧率 |
| 浏览器音频 | `CarPlayAudio.browserTimestamp`：以首个RTP值和本地arrival为锚，按协商采样率计算时间；既有500ms偏差重锚策略；为浏览器本地播放映射而非绝对原生PTS | 保留；不同流独立锚点及视频本地入口时间不能证明原始跨流同步 |
| CarLife | `CarLifeOutput.swift`：media framing有UInt32 timestamp（默认0），视频直接封包仍为0；`CarLifePCMQueue`按采样时长推进deadline；Build023已有实际TCP进度唤醒或队首过期截止 | 没有确定目标时戳单位/时基及映射，保持原值；保留发送节奏及背压 |
| 通用亿连 | `VideoTypes.EncodedFrame.wireBytes`仅LE长度与Annex-B；presentationTime仅信息；`MediaChannelHandler`现有114拉帧；`LinkSession`采样时钟和Build267事件唤醒 | 不向媒体包添加不存在的时戳；保留拉帧、必要发送节奏和专用车型原路径 |

本轮范围是已恢复仓库和交接证据。历史索引中的原始上游档案未重新取得；未获取新物理车机抓包或iPhone实测，不能宣称已证明未知字段含义。没有新证据支持删除其余采样时钟、拉帧等待、过期截止或重连等待，故不删除。不新增时钟协议、计时器、缓冲、重协商或自定义字段。

## 实际源码修改

`App/DerPlay/Outputs/Browser/VideoOutputServer.swift`：原先在`append`记录诊断入口时间，随后异步排队；`appendOnQueue`却在完成NAL处理及样本组装后再次读取`nowUs()`，使WebCodecs/MSE帧头和GOP时龄隐去队列及封包处理延迟。现在在既有浏览器输出入口（通过isCurrent之后、入队之前）读取同一既有DispatchTime微秒时钟，作为必需参数传入`appendOnQueue`并保存到Frame；发送及回放复用此值。该时间不代表网络硬件到达、源端采集或CarPlay PTS。GOP原750ms跨度/1500ms时龄阈值和Raw回放规则不变，对反向或未来边界先检查再执行UInt64减法，防止下溢。`lastPictureUs`保持原处理时刻以维持现有源watchdog策略。保留12 MiB单份GOP缓存、NAL范围复用、WebCodecs/MSE/Raw封包、关键帧恢复、原生音视频协商、首页、设置、CarLink、两轮车专用车型及Build018回退。

## 实际测试结果与限制

18项定向检查均退出0（详见Evidence/Build268各日志及final-results.tsv）。新增 `test_media_clock_boundary268.py` 从生产代码提取原RTP到浏览器映射，以6种采样率、32位回绕、突发到包和原500ms重锚边界执行真实Swift编译；认证及各时钟来源为静态核对，不是物理网络解密测试。`test_browser_run_retirement.py` 挂起浏览器队列40ms，验证实际入口stamp在挂起期间捕获且退役帧不进入输出；`test_browser_single_gop263.py` 验证WebCodecs及timed MSE帧头保留原stamp，过期/反向/未来GOP边界安全，四种真实H264/H265码流各12帧三种输出共144次FFmpeg像素哈希相等。旧格式夹具同步传入必需入口stamp；H264真实Chromium MSE通过，HEVC及WebCodecs在当前Chromium不可用；HEVC码流由FFmpeg验证，不冒充浏览器实际解码。CarLife新旧版本完整封包及恢复（36帧）和亿连三种H264 Profile（270帧）回归、CoreMedia样本准备（60帧）、原PCM16、音频时序、Build018、当前架构、版本及语法均通过。CoreMedia为内存块API替身；网络回调为夹具；未执行完整Apple SDK/Xcode、真实车机、Windows物理环境或全量Core suite。未宣称物理音视频同步、CPU、内存、功耗或延迟改善，不推送远程。

## 下一步

Build269对应第8项。优先完成正式Apple SDK编译，并在实际iPhone、浏览器、CarLife和通用亿连设备使用相同配置、相同码流及可对照的运行时长测量首帧时间、端到端延迟（需明确起止测点）、音视频偏差、CPU、内存、功耗及热状态。先保留证据，再针对已证实瓶颈修改，不以Linux夹具代替设备实测。第7项未能闭环的原生PTS和跨时钟映射仍保留在VIDEO-03，待真实协议证据。
