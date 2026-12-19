# F04 Build145 真机与原生 CarPlay 对照验收表（NOT RUN）

每条独立记录 commit/tree、实际 Build、Runner/Xcode/SDK、iPhone 型号/OS、车型/设备/固件、模式、音频开关、连接顺序、系统输出端口类型（不记录 UID）、源 codec/rate/channels/bit depth（未知则 UNKNOWN）、背景/PiP、现象、时间戳日志、PASS/FAIL/BLOCKED/NOT RUN。相同设备及内容对照 Build144 与候选；另对照原生 CarPlay，不虚构原始采样格式或硬件输出。停车进行测试。

| 场景 | 步骤与通过条件 | F04 项 | 状态 |
|---|---|---|---|
| 本机虚拟 CarPlay 音频关闭 | 预先播放音乐，连接投屏、关闭通道后重协商，视频和触控正常；实际无音频 SETUP/解码，系统选定设备仍出声；断开不自动抢占或恢复用户暂停音乐 | B01–B05/D01/E01/E06 | NOT RUN |
| 音频开启/端口路由 | AAC/PCM/Opus 按实际协商；本机、蓝牙 A2DP/HFP、车机、AirPods 分别测试控制中心选择；虚拟回环无声问题保护、真实车机不误重定向 | B02/C01–C06 | NOT RUN |
| 特殊车型 | NS125LA、RT150E、UFR150 VVL、EasyConn legacy 强制兼容、出画、触控、恢复；与其他既有车型同配置对照 | B06/I04 | NOT RUN |
| 音质和时钟 | 固定有效样本、源与目标实际格式、音量/输出路由；相同负载测 CPU/RSS/热、端到端延迟、音画偏差/长时漂移；记录系统变换与协议必要解码，听感不单独证明无损 | A03/A05/D02–D08/H01–H05/I02/I07 | NOT RUN |
| 音乐加导航 | 音乐播放或暂停两类；导航插播、结束、启停投屏、前后台；无不必要暂停/自动恢复，伴音按系统规则 | E01/E02 | NOT RUN |
| 电话及第三方语音 | 来电接听、拒绝、挂断；出站及微信等第三方通话；麦克风权限、输入/输出路由、隐私、结束后用户意图、浏览器禁止私密流 | E03/E04/G05 | NOT RUN |
| Siri 与车把 | 车把/触控唤起 Siri，播放、语音输入、退出、Home/Back、音量；交换头盔/车载蓝牙或 HFP 模式，同 UID 路由域变化；旧写入与手势不污染新路由 | E05/G01–G05 | NOT RUN |
| 中断与媒体重置 | 许可/拒绝自动恢复、重复或缺失结束事件、后续配对许可；系统重置、锁屏/解锁，确认用户意图及连接生命周期 | F01–F05/I03 | NOT RUN |
| PiP | 自动与手动进入/退出、停止过程中断开/重连、PiP 与保活持有交错、AVKit 真正回调；无提前释放、重复激活、陈旧音频或视频画面 | F02/F04/F06/I03 | NOT RUN |
| 浏览器/仪表 | 浏览器伴音启停、后台/暂停/恢复、慢队列、主副屏换页、同机和外部设备；保持源采样率/声道，过期音频不突发；视频/触控/BMS 正常 | D04–D08/F05/I02/I04 | NOT RUN |
| ABI 与安装 | Apple Silicon full（Intel 备用；依原总门禁双 runner 分别记录）；四种 native links、真实 descriptor、SDK common ABI、独立 Provider 生命周期、合法 IPA hash/签名、Windows 实际执行 | I05/V07–V16 | NOT RUN |

每一失败须记录复现步骤、期望、实际、日志与下次复验接口；不因模拟成功或连接成功关闭对应项。高位深、多声道、无损/Atmos 只有实际协商与链路证据才可标 PASS。

## Increment8 新增路由验收项（仍为 NOT RUN）

- 在同一 iPhone/OS/车机组合下，分别启用/禁用麦克风协商；检查 `.playAndRecord` 的 `categoryOptions` 包含 A2DP 输出准入，且只有需要输入时启用 HFP。
- 控制中心依次选择 Bluetooth A2DP、Bluetooth HFP、AirPlay（如有）及 CarPlay；每次记录系统 route-change reason、category/mode/options、currentRoute 输入/输出 port type、可用输入端口类型、采样率和声道数。确认选择后不自动跳回。
- 对 `.carAudio` 路由单独记录音频是否被抑制、是否有真实外部扬声器输出。不要仅凭 `.carAudio` 标记认定它是物理或虚拟设备；不要为了通过测试重新启用 speaker override。
- 对比普通 `.playback` 与 `.playAndRecord`，确认 A2DP 不因双工会话而从可选输出列表消失；检查同一设备支持 HFP/A2DP 时系统优先级变化及音质。

## Increment19 新增验收（NOT RUN）

- **原生系统输出准入**：对本机 CarPlay 的每个非浏览器外部输出模式（CarLife、亿连及各既有仪表输出）分别设置全局/设备音频开关开/关，确认 `.phone` 选择时使用原生 AVAudioEngine/系统当前路由；开关关闭时不声明音频能力且视频/触控仍正常。特殊强制车型单独记录兼容例外。
- **浏览器与原生输出互斥**：浏览器输出模式分别选 `.browser` 和 `.phone`；前者必须等待可播放浏览器 WebSocket `ready` 握手并只转发到浏览器，后者走本机系统路由且浏览器不接收 PCM。通话/Siri/模糊兼容输入仍不得转发到 LAN。
- **CarAudio 路由稳定性及回环**：控制中心选中 `.carAudio` 后确认 AVAudioSession 实际激活、输出不自动跳回、声音可听且无回声/循环；再切换 A2DP/HFP、AirPlay（如有）及扬声器。记录 route-change reason、category/mode/options、输入输出 port type、采样率及声道；不记录 UID/名称、不强制扬声器、不用端口类型区分物理/虚拟设备。
- **音频重新协商预算隔离**：先消耗两次画面性能重启，再模拟浏览器最后一个音频接收端断开/重新连接；确认音频能力重新协商仍可执行，后台状态变化合并并在回前台执行，单次手动投屏最多四次音频协议重启，手动新投屏重置预算。

## Increment20 priority acceptance (NOT RUN)
- Test parked at low volume. For native phone output on CarLife, automotive EasyConn and browser, start without a receiver, confirm no audio declaration after 8 s; connect receiver and confirm one fresh negotiation after 3 s stable readiness, then disconnect and confirm withdrawal. CarLife pause must not restart; short reconnect must not restart. Test global/device off, video/touch/BMS and manual restart after budget exhaustion.
- On the original iPhone/car reproduction, compare local-only audio disabled, browser forwarding and native phone output. Select CarAudio in Control Center; verify actual audible output and no loop/echo or bounce. Stop immediately if feedback or repeated audio occurs; disable audio channel and reconnect. Do not mark C06 passed based on the absence of the old log message.
- Verify microphone permission/phone/Siri, full media retirement, subsequent music-only activation (owned duplex -> playback), pre-existing duplex retention, A2DP/HFP switching, background/PiP and media-services reset. Capture actual category/mode/options and route types without identifiers.
