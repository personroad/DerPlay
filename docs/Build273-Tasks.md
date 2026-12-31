# Build273 — CarLife 音乐突发输入与PCM队列时序审查

基线 Build272 `91929123e620271db055dd732080132f7299618d`，完整交付文件/源码哈希与Git历史已验证。本轮执行 NEXT-02（AUDIO-02）；阶段审查及局部优化完成，实际最低连续播放缓冲和端到端延迟未完成，不销项。保留原38项正式任务、此前八项优化、10项新阶段任务及取消/冻结决定。

## 历史设备证据与边界

仅统计用户上传 DerPlay-diagnostics-3.txt 第60751行Build271身份起至末尾（70257行）；SHA256 `47efe458e9e34589479647ed1d018f5666d43cb9a1a0d73d7ad5a28f19757dc6`。310条 `CarLife PCM stream=102`，各窗口平均等待中位218ms，最大566ms；最大输入间隔的窗口中位404.5ms，最大TCP写入间隔的窗口中位27ms；32616个queueSamples，按窗口已截断平均值加权约233.331ms。socketBacklogRetries合计0；7条retired丢弃记录，未见queueFull/expired丢弃。第65250行最大等待566ms、输入间隔417ms、TCP间隔27ms、窗口平均369ms、129个样本、无丢弃。存在更长间隔（最大输入16005ms/TCP15616ms），没有逐包或播放侧数据，不能当成实际音频中断，也不能宣称零卡顿。

- 62535、62660、62666附近：车机AAC unsupported、原生102流AAC-LC 44100Hz双声道、通道3 PCM16；62672-62686附近记录输入约400ms间隔与发送约27ms间隔；62674附近B02解码最大815us。189条B02流102日志含不同输出模式，各窗口解码最大值中位706us、最大12318us，不当作CarLife独立测量。原始诊断含私人设备信息，不复制进交付包；保留来源哈希与可复核行号/聚合。
- `AudioStream`认证RTP时间戳及 `CarPlayAudio.receive` 单调检查；`browserTimestamp` 基于实际采样率映射到本机到达时间，500ms重新锚定逻辑不变。CarLife适配层当前按PCM帧数/实际采样率计算本地发送期限，不将浏览器锚定时间冒充车机播放时钟；协议未证明绝对PTS/接收端缓冲反馈语义。AAC/Opus有状态AVAudioConverter保持实际协商采样率，AAC不支持时必要解码，VehiclePCM16现有量化/封包不改。
- 44.1kHz每1024采样帧23.21995ms，理想18包同时到达按采样时钟发出，内容长417.959ms，平均本地排队197.370ms，末包394.739ms。不是逐包真机重放；不能由218ms中位数直接减去197ms得出可删延迟。实际最低连续播放缓冲取决于车机消费和输入间隔分布，现有日志无法证明。
- 现有 `resumeDeadline` 为 max(now, nextDeadline)，没有固定预缓冲；750ms/96包音乐队列及450ms导航队列是上限，不是目标等待。现有半包间隔 catch-up 下限、期限（limit+100ms）、背压事件完成/到期、原生采样时钟、声道和字节顺序完整保留。

## 实际源码调整

`App/Protocols/CarLife/CarLifeOutput.swift`：仅成功提交stream102 PCM后，`nextWrite(...retireIfEmpty:true)` 在同一锁内计算并保存下一采样期限；若队列已空，退休worker而不再安排只用于发现空队列的异步回调。生产者先到则既有worker继续；生产者后到则新worker按保留边界恢复，不能提前发送；迟到新包沿用既有空队列恢复规则。失败/丢弃、AAC、stream100、导航、Siri、通话及其他输出不启用此分支。理想测试中的空回调每次排空最多省一次；没有测量真实CPU或延迟改善。实际OS调度不保证完全一致，不把理论时序当真机结果。

`headWithDeadline` 在既有锁内返回head及当前计划期限，不增加额外锁获取。成功提交stream102 PCM时复用既有窗口统计，增加 `musicPCMScheduleSamples`、`plannedWaitAvgMs`、`extraWaitAvgMs`、`extraWaitMaxMs`。planned=min(本地排队等待, max(0, 当前计划期限-入队时刻))，extra=实际等待-planned；计数仅覆盖有期限的成功本地发送提交，不等于TCP完成，更不等于车机播放。计划期限可能包含前序排队或调度修正，不证明全部为不可删等待；额外时间可能含调度/背压，不证明全部可删除。失败/退休/非音乐不混入分项，原统计和日志节奏保留，无逐包日志、无新增计时器。既有CarPlay原生协议、系统音频回退、CarLink、专用车型、BMS及UI均不变。

## 测试

`Tools/test_carlife_audio_progress.py` 已有独立门禁内新增实际生产Swift队列/诊断夹具：6采样率（8/16/24/32/44.1/48kHz），FIFO/期限，空回调省略，生产者在退休前后两种顺序，长间隔，清理和旧token隔离，18包理想算例，实际诊断窗口分解/样本数/旧run及导航隔离；原TCP事件、AAC与导航通道、过期和旧连接隔离测试保留。11项定向脚本最终exit0：carlife_audio_progress、carlife_audio_negotiation、carlife_audio_capabilities、audio_ingress_timing、system_audio_fallback、recovery05_aac_passthrough、derplay_build_version、output_resource_retirement、audio_capability_admission、native_input_policy、carlife_discovery_diagnostics。Swift parse、git diff检查通过。额外资源释放夹具首次失败，Build272原源码复现相同缺少discoveryInterfaceLogged/discoverySendReportLogged字段；只补两个夹具字段，原断言不删，独立复测通过。原失败及基线复现保留。上轮未完成native_input_policy本轮通过。22个独立门禁/19个F04清单不变，未完整执行Full或Apple SDK，未执行273真机或声学测试。

## 新阶段执行台账（当前有效）

| ID | 优先级 | 任务 | 关联 | 当前状态 |
|---|---|---|---|---|
| NEXT-01 | P1 | 浏览器刷新率波动及频繁自动重启 | CAP-03、CONN-02 | Build272源码阶段，待真机 |
| NEXT-02 | P1 | CarLife音乐突发输入及PCM缓冲延迟 | AUDIO-02 | Build273审查及局部优化，本地通过；最小播放缓冲、端到端及真机待验证 |
| NEXT-03 | P1 | 通用亿连114拉帧及视频队列积压 | VIDEO-02 | 待开发，下一项 |
| NEXT-04 | P1 | 亿连实际发送帧率及限制机制 | VIDEO-03 | 待审查 |
| NEXT-05 | P2 | CarLife原生动态帧率请求 | VIDEO-03 | 待协议依据 |
| NEXT-06 | P2 | 亿连主动探测及车机连接 | CONN-01 | 待审查 |
| NEXT-07 | P2 | Siri及通话期间后台保持恢复 | AUDIO-03 | 待审查 |
| NEXT-08 | P2 | 关键帧恢复请求必要性 | VIDEO-02 | 待审查 |
| NEXT-09 | P2 | Windows IPA下载超时及EOF | WIN-02 | 待审查 |
| NEXT-10 | 验收 | Build261与Build271实际性能对照 | PERF-02 | 待真实设备；旧269工具仍固定261/268，需要先更新验证 |

真机验收：相同车机、AAC-LC 44.1kHz/2ch、相同音乐、网络及负载，记录新旧队列等待、样本数量、计划与额外等待、TCP间隔、丢弃及背压、实际听感/中断、外部声学延迟；保持导航/Siri/通话/系统回退回归。仅有真实播放证据后才评估必要缓冲及是否可以调整发送节奏。下一项NEXT-03通用亿连114拉帧及视频积压，原生协议优先，不任意丢帧、不影响专用车型。无远程推送。
