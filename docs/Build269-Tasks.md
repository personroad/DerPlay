# Build269 — 真机性能对照测量准备（第8项，尚未完成实测）

基线 Build268 `85408fd9b5796fa507209e5d4868dcd9bda32ec2`；优化前对照 Build261 `bdf66699236601539dcace6850d27eb42b6b9e7b`，均在当前完整Git历史中。Build269只增加离线证据工具、测试和文档，并更新App/Widget版本；不修改运行中的音视频、UI、协议或采样时序，不增加日志、定时器、媒体缓存，不改CarLink/专用车型/Build018系统音频回退。原38项任务不增减；PERF-02仍为黄色。第8项无真机证据，7/8源码及审查阶段进度保持不变。

## 现有测量边界

- `App/Protocols/CarPlay/Receiver/NativeReceiver.swift` 的 `recordPerformance` 在 `#if DEBUG` 内，五秒窗口输出输入FPS、队列及单核100%的进程CPU、热状态等；不能当作Release测量或实际显示帧率。
- `App/ProjectionMemory.swift` 使用 `TASK_VM_INFO` 的 `phys_footprint`；`ReceiverViewController.swift` 的定期内存采样仅AE6，其他部分车型有特定日志；不修改这些受保护行为。
- `ProjectionVideoDiagnostics.swift` 五秒窗口包含本机写入数、发送速率、队列、丢弃原因、局部耗时及浏览器RTT；写入完成不等于车机显示，RTT不是单向端到端延迟，计数不等于物理显示丢帧。既有滚动日志可辅助定位，不替代统一外部测量。Build268的本地入口时间也不是原生PTS。

## 真机执行规程

1. 从本包Git历史分别恢复两个固定SHA至独立目录（`git worktree add --detach <目录> <SHA>`），以相同Xcode、SDK、依赖、签名方式、Release配置构建并记录CI Run/日志、实际IPA SHA及内嵌源码提交。安装前核对App显示版本/提交。不要使用模拟器、Debug日志或Linux夹具冒充设备测量。Build269是工具交付版本；主A/B仍用261和268，不用269替代历史样本。
2. 同一接收iPhone、同一发送iPhone（若适用）、同一车机/浏览器版本、同一Wi-Fi条件、编码/分辨率/帧率上限、音频路由/格式、首页预览状态、屏幕亮度、系统版本、环境温度、起始热状态、充电/电量条件、工作负载、采样工具及采样间隔保持一致。使用设备别名，不记录序列号、MAC、账号、位置或私人语音。每种模式三组配对，交替261/268先后，冷却恢复到相同起始状态。不同配置另建一份清单，不混合统计。建议预热2分钟、稳态10分钟、长稳态至少60分钟；首帧另用一致的冷启动定义/流程，不把预热后的首帧当冷启动。
3. 使用可重复的测试动画和音视频同步闪光/短音（非私人内容），源端与目标端置于同一高帧率摄像机或同一采集时基内，记录真实源事件到目标实际显示/发声。先校准采集链路、帧率/音频时钟及麦克风距离；标注精度和样本数。无法观察源端时留空端到端指标，仅另记局部延迟。车机测试在停车安全环境进行。
4. 使用实际Apple设备上的Xcode Instruments采集目标App进程CPU和物理内存（需支持相应统计及导出），明确单核100%口径、采样间隔和稳态窗口；CPU峰值/内存峰值是采样峰值。若只取得RSS或其他内存指标，不填phys_footprint栏。避免把系统总CPU当App CPU。实际显示FPS用目标呈现计数或外部可见帧测量，不用TCP发送数替代。视频掉帧需要可识别的预期源帧序列；卡顿、音频中断按事前定义的阈值计数，两版本相同。源本身无变化不算卡顿。
5. 功耗需可校准的电源/电量测量，记录测量范围（整机或外部供电）、充电状态、环境及时间。平均W与累计Wh分开；Instruments能耗等级或电池百分比不能直接转换为W/Wh，无法获得则留空。热状态按系统nominal/fair/serious/critical记录最高状态及对应时间，不等同摄氏温度。长稳态时记录实际连续无故障时间，任何断线/崩溃/人工停止须注明。

## 16项指标（原14行拆分视频丢帧/卡顿及能耗/平均功率）

| 字段 | 单位/测点 |
|---|---|
| first_frame_ms | 启动指令实际发生至首个有效目标画面 |
| video_e2e_ms | 源可见事件至目标可见事件，固定统计方法（如每轮中位数） |
| audio_e2e_ms | 源测试音发生至目标实际发声，同一采集时基 |
| av_offset_ms | 同步测试音相对目标画面偏差，音频晚为正；保留符号 |
| cpu_mean_pct / cpu_peak_pct | App进程CPU，单核100%，固定采样窗口 |
| footprint_mean_mib / footprint_peak_mib | App物理内存采样均值/峰值，MiB |
| display_fps | 实际目标呈现帧率 |
| video_drops / video_stalls | 预期帧丢失数 / 超过预定义间隔的卡顿次数 |
| audio_interruptions | 超过预定义间隔的意外中断次数 |
| energy_wh / power_mean_w | 同一已校准测量范围的Wh / W |
| thermal_max | 0 nominal / 1 fair / 2 serious / 3 critical |
| stable_duration_s | 实际连续无故障秒数，附停止原因 |

## 离线证据登记

`Tools/device_performance269.py` 使用Python 3.10+标准库，无网络、无设备访问。空白模板 `docs/Build269-Device-Evidence-Template.json` 含4模式×3配对×2版本的24个运行槽位，每次16个指标，均为null；64个模式/指标单元均无配对结果。填写每对config及两次实际run的config（必须一致）；`commit`已固定。每个已测指标填写value、可复现method（包括测点/工具/阈值/统计）、相对证据路径及SHA256。证据可为同一原始文件中的多个指标，方法注明提取位置。未测四字段保持null。数字0只用于确实测得零的项目。证据根目录内存放经隐私处理的原始记录或导出；需要进一步审查时保留原始记录本地。工具只校验格式、文件哈希、配对条件和方法一致性，不验证物理来源或测量准确性，不自动判定PASS。摘要给出每版本中位数和配对差中位数，少于三组为insufficient-pairs；即使三组齐全仍为review-required。热状态等序数不能作百分比改善；有符号AV偏差需另看绝对值/分布。

```sh
python Tools/device_performance269.py template device-results.json
# 填写 device-results.json 并保存证据文件到 evidence/（不上传私人内容）
python Tools/device_performance269.py summarize device-results.json --evidence-root evidence --output device-summary.json
```

输出文件禁止覆盖。复测使用新文件。真实A/B结果、编译证据及设备人工审核完成前，不得将第8项标绿。无真实设备或Apple SDK时停止在准备阶段，不编造性能数据。
