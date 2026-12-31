# Build274 — 通用亿连114拉帧与视频FIFO积压审查

基线 Build273 `e12d096479dd18e00965eba75f803245e20fc632`；已核对交付ZIP SHA256、3548项固定文件、1109项跟踪源码及完整Git历史。NEXT-03（VIDEO-02）阶段审查、局部优化与诊断分项，真实积压改善待验收；不缩小容量、不随意丢帧、不重新编码兼容原生码流。原38项、此前8项优化、新阶段10项及取消/冻结范围完整继承。

## 历史真机证据

仅统计 DerPlay-diagnostics-3.txt 第60751行Build271身份起至70257行，SHA256 `47efe458e9e34589479647ed1d018f5666d43cb9a1a0d73d7ad5a28f19757dc6`。34条EasyConn-PXC-TCP遥测，26条有实际写入；合计2704帧本地TCP写入，340次missedPulls（不是视频丢帧）；最高输入49.0 FPS、输出46.6 FPS；各窗口最大队列等待中位78.8ms、最大273.0ms；各窗口最大写入耗时中位1.75ms、最大9.4ms，超过50ms合计0；队列峰值6、pendingPullsPeak均1，7个窗口writeBacklog合计133（丢弃帧计数而非溢出事件数）。日志窗口有边界及门禁前丢弃限制，不能等同全部输入或实际车机呈现。

- 69370：00:05:26.165，8.2s窗口，inFPS42.4/outFPS34.7，队列峰6，queueMax103.6ms/writeMax2.7ms，writeBacklog63。
- 69832：00:06:16.278，inFPS19.7/outFPS18.5，queueMax82.2ms/writeMax9.4ms，writeBacklog7。
- 70015：00:06:56.540，5s窗口，inFPS/outFPS均9.0、45帧完成，队列峰6，queueMax273ms/writeMax0.5ms，9次空拉帧、drops=0。最大排队与最大写入、丢弃不在同一窗口。
- 70245：累计至窗口末2704帧、340次missedPulls。旧pendingBytesPeak全为0：原PXC只报告帧数，不能据此认为没有载荷占用。原pendingPullsPeak只描述桥内requests所有权，不是网络在途请求数。
- 原始日志含私有设备信息，不复制入交付包，仅保留来源哈希、行号及已脱敏的聚合/发送遥测。

## 实际链路与原因边界

`LinkSession.serveMedia` 同一媒体连接逐条读取并await处理；`MediaChannelHandler.onDataNext` 在授权后统计114，调用 `VideoFrameSource.nextFrame`，每次最多返回一个 `[i32 LE size][AnnexB AU]` 或通用模式最多200ms无帧后的4字节零长度NO_FRAME。TCP本地写入完成后才计实际写入，非车机ACK或实际显示；未认证、关闭或真实写入错误的原保护不变。不同媒体连接可能并行，不能假定全局只有一个socket。通用原生码流由 `offerDirectH264` 直接进入唯一 `FrameQueue(capacity:6)`，聚合8 MiB限制；无第二FIFO、无每帧强制间隔；兼容专用路径保持原计数限制及行为。`FrameQueue.push` 满6帧或超过聚合字节边界时清理依赖组，若新帧是IDR则作为新GOP，否则关门并按原有门控请求关键帧。超过单帧8MiB沿用外层拒绝及诊断；不更改旧drop计数语义。没有充分证据证明133帧均由帧数而非字节限制触发，也没有逐114接收时间/车机消费数据。

273ms发生于队列等待阶段（入桥至被取出），不包含随后TCP写入。6帧/拉帧节奏与突发生产可产生较长等待；例如6帧等待45ms一次取帧约270ms，仅为示意，不是对真实车机请求间隔的反推。原日志没有证明可删除协议等待，不能认定车机限帧或固定30FPS为根因。NEXT-04独立审查实际发送帧率及参数语义。

## 生产源码变更

- `App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Video/FrameQueue.swift`：新增可选 `cancelResolvedTimeout`（默认false），仅 `EasyConnPxcBridge` 的rawGenericCanvas传true。空FIFO等待时在同一锁内安装超时任务与continuation；实际帧交付后取消已解决等待的Task，close时取消尚待完成的Task并返回nil；已到期仍按原ID仲裁，边界竞争只允许一次完成。真正超时及既有200ms上限不变；已有队列直接出队，不额外创建超时任务。专用路径维持旧超时语义，默认参数false。没有新增计时器或改变队列帧/字节容量及GOP处理。取消sleep可减少一次已失效到期回调；不能由此断言解决273ms等待或减少133帧丢弃。若超时与交付竞争，既有ID检查仍保证安全。
- `App/Protocols/EasyConn/EasyConnPxcBridge.swift` 及 `App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift`：仅通用路径利用现有5秒统计窗口，记录 `handled114`（经授权进入bridge处理的pull数）、`queuedAt114`（处理开始时队列非空的次数，不是已发送数）、`handled114GapMaxMs`（相邻本机处理间隔）、`writeToNext114MaxMs`（最近一次成功本地视频写入完成至下一次处理114的观测间隔，跨窗口保留但会话reset清空，未观察不输出）。后一项是会话级观测，非每socket RTT、车机ACK或网络到达时间；包含本机处理与车机节奏，不能作为单向网络延迟。`pendingBytesPeak` 改用队列帧数+有效载荷字节同锁快照，最多扫描6帧，不含in-flight、缓存IDR或OS缓冲，也不是连续精确峰值。其他模式输出原字段及行为不变。无逐帧日志；不把本地队列遥测冒充显示端测量。
- 原 `MediaChannelHandler`、`LinkSession`、PXC封包、原生适配/编码、6帧/8MiB容量、IDR恢复、音频独立通道、Build273 CarLife PCM、Build018系统回退、CarLink/BMS、专用车型配置与UI未改。没有修改FPS限制、连接探测或动态协商。

## 实际回归

12个定向Python脚本最终退出0：easyconn_video_pull（新增实际生产FrameQueue及Bridge函数夹具，40次已解决超时任务的Task.isCancelled及实际任务完成、2个关闭等待、真正超时、重开、20次期限竞争的恰好一次交付、FIFO字节/顺序、专用默认false、实际统计窗口/跨窗口/reset/其他模式隔离；追加同文件只读测试extension以观测真实Task，未替换计时器）、easyconn_single_video_queue、generic_easyconn_h264_relay（Baseline/Main/High各90，共270幅真实FFmpeg像素哈希一致）、generic_easyconn_canvas_preflight、derplay_easyconn_generic、easyconn_audio、derplay_build_version、analyze_video_windows、carlife_audio_negotiation、system_audio_fallback、output_resource_retirement、media_channel_retirement。Swift Core构建成功；最初外层调用未留退出码且filter LinkHandlerTests未匹配任何测试，保留日志，不计通过；改用构建出的实际XCTest二进制执行 LinkMediaHandlerTests 19/19、4项定向LinkEndToEndTests 4/4（NO_FRAME恢复、未认证拒绝、实际断线恢复、导航尾包），均exit0。没有宣称完整Core suite或Full执行。Swift语法及Git差异/保护检查另列。22独立门禁与19 F04清单未改，新测试已纳入现有easyconn-video-pull门禁。

当前Linux，未进行正式Apple SDK/Full、Windows实际OS或Build274真机测试。真机比较相同车辆/画布/码流/FPS/网络/操作：核查新handled114及queuedAt114、实际FIFO有效载荷、writeToNext114MaxMs、queueMaxMs、真实TCP写入及所有丢弃原因、空拉帧和关键帧恢复、车机实际显示/音频连续性；才据此判断生产与拉帧节奏、帧数或字节容量是否确为限制。不要据现有数据缩队列或强制丢帧。

## 新阶段执行台账（当前有效）

| ID | 优先级 | 任务 | 关联 | 当前状态 |
|---|---|---|---|---|
| NEXT-01 | P1 | 浏览器刷新率波动及频繁自动重启 | CAP-03、CONN-02 | Build272源码阶段，待真机 |
| NEXT-02 | P1 | CarLife音乐突发输入及PCM缓冲延迟 | AUDIO-02 | Build273审查及局部优化，最小播放缓冲/真机待验收 |
| NEXT-03 | P1 | 通用亿连114拉帧及视频队列积压 | VIDEO-02 | Build274局部优化及分项诊断，本地通过；积压根因细分及实际改善待真机 |
| NEXT-04 | P1 | 亿连实际发送帧率及限制机制 | VIDEO-03 | 下一项，待审查 |
| NEXT-05 | P2 | CarLife原生动态帧率请求 | VIDEO-03 | 待协议依据 |
| NEXT-06 | P2 | 亿连主动探测及车机连接 | CONN-01 | 待审查 |
| NEXT-07 | P2 | Siri及通话期间后台保持恢复 | AUDIO-03 | 待审查 |
| NEXT-08 | P2 | 关键帧恢复请求必要性 | VIDEO-02 | 待审查 |
| NEXT-09 | P2 | Windows IPA下载超时及EOF | WIN-02 | 待审查 |
| NEXT-10 | 验收 | Build261与Build271实际性能对照 | PERF-02 | 待真实设备；旧269工具仍固定261/268，需先更新验证 |

下一项NEXT-04：追溯REQ16显式FPS、兼容fallback 30、原生CarPlay实际声明、编码器目标/直通准入及实际114送帧统计；不把配置目标当作已验证车机能力，不以强制丢帧达到统计目标。原生协议优先。无远程推送。
