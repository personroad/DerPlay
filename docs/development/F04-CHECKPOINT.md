# F04 开发检查点（Build144 基线 → Build145 开发中，非正式候选）

基线 7655ffef。宿主车把音量回写增加路由保护；Core 播放队列增加非法参数及整数溢出防护，正常缓冲阈值不变。引擎及 SDK 未改。Apple 构建、设备及跨工具链未验证。

最新工作见 [第三次接管增量与证据范围](F04-TAKEOVER-INCREMENT3.md)，前序见 [第二次接管增量](F04-TAKEOVER-INCREMENT2.md)。此前进展及本地/外部边界请见 [接管检查点](F04-TAKEOVER-CHECKPOINT.md) 和 [设备验收表](F04-DEVICE-ACCEPTANCE.md)。原有 54 项全部保留；以下历史部分状态不因新增测试源码而视为验收。

| 编号 | 任务 | 验收要求 | 当前状态 |
|---|---|---|---|
| A01 | 梳理所有音频会话调用 | 明确各模块对系统音频的操作 | 部分：共享会话调用静态审查 |
| A02 | 梳理所有音频数据传输路径 | 明确哪些声音经过 DerPlay | 部分：接收、解码及浏览器分支静态审查 |
| A03 | 增加音频格式诊断 | 记录编码、采样率、位深、声道 | 部分：浏览器输出按音频流记录源 PCM commonFormat、采样率、声道、交错布局及 stride；仅格式变化时记录，尚未覆盖所有原生/压缩链路；第二次接管：协商日志明确原始 PCM16 BE，浏览器输入诊断按实际 Int16/Float32 布局；未知压缩输出位深不作假定。 第三次接管：原生播放启动增加 Mixer 和 iOS 会话采样率、声道诊断；Apple 输出实测待验收。 |
| A04 | 增加音频路由变化诊断 | 追踪路由变化及主动操作 | 部分：保活期间记录系统变化原因及输出端口类型 |
| A05 | 建立 Build144 音频行为基线 | 提供优化前后的对照依据 | 待实施或专项验证 第三次接管：明确 Build144、Build145 与原生直出对照的格式采证条件；尚无实测基线。 |
| B01 | 完善现有音频通道开关 | 统一开关实际含义 | 部分：16组合能力判定测试通过；接管：新增宿主浏览器统一有效准入、声明与回调检查；Swift 64组合待运行。 |
| B02 | 开启时声明真实音频能力 | iOS 识别兼容车载音频能力 | 已有条件声明，待设备 |
| B03 | 关闭时取消音频能力声明 | 重新协商后对应音频路由不再出现 | 已有条件声明，待设备 |
| B04 | 关闭时停止对应音频流接收 | 不创建无用解码及播放链路 | 已有流接收条件，待设备；第二次接管：整批禁用音频预检在媒体资源分配前拒绝，静态通过；实际 RTSP/iOS 待测。 |
| B05 | 音频和视频能力解耦 | 尽可能保留视频及触控 | 待实施或专项验证；接管：新增实际 /info 非音频字段等价测试、禁用音频 SETUP 后主副屏测试（待 Swift/Apple）；真实触控协商待设备。；第二次接管：混合 SETUP 完整预检，已存在视频监听器和待用屏幕 ID 不因后续字段不合法而提前变更；资源分配失败及真实对端协商未验收。 第三次接管：SETUP 全部端口和解码器暂存后切换，新增后续 socket bind 失败保留现有主屏/音频的 Apple smoke，待运行。 |
| B06 | 特殊车型强制音频兼容 | 保护 NS125LA 等车型正常出画 | 部分：强制车型规则保留，待设备 |
| C01 | 限制强制扬声器输出 | 不覆盖用户选择 | Build146 Increment1 已移除主动 `.speaker` 覆盖；当前仅对 `.carAudio` 本机回放做隔离，物理/虚拟端口身份仍不可判定，设备待验 |
| C02 | 治理 `.defaultToSpeaker` | 仅在必要场景使用 | Build146 已从投屏播放路径移除 `.defaultToSpeaker`；双工会话路由选项按麦克风需求配置，设备待验 |
| C03 | 治理 `.playAndRecord` | 无麦克风需求时避免使用 | 部分：常规播放仅在麦克风协商时使用 `.playAndRecord`；虚拟回环规避仍需该类别 |
| C04 | 统一共享音频会话操作 | 防止不同模块互相覆盖 | 部分：投屏类别/激活及虚拟路由策略集中至 ProjectionAudioSession；CarPlayAudio 不再直接设置类别/激活；后台保活/PiP 仍需进一步统一异步状态机，Apple 风险待验收；接管：恢复缺失 shared auxiliary API，跨模块公开入口修复；静态接线通过，实际 Apple typecheck 待运行。 第三次接管：后台保活和 PiP 在宿主共享同一原子租约快照，Apple 生命周期待验收。 |
| C05 | 跟随系统控制中心选择 | 不主动抢回音频路由 | 部分：不再覆盖输出路由；Increment8 为 `.playAndRecord` 补充 A2DP 输出准入、仅麦克风需要时启用 HFP，并记录 route-change reason、类别/选项和端口类型；真机待验 |
| C06 | 处理 CarPlay 音频回环 | 保留必要的无声问题保护 | 部分：Increment20 本地 Provider 源码审查后移除按 `.carAudio` 端口类型的无条件静音，保留 SETUP 单路输出及私密流隔离。设备级回环、路由跳回、无声仍待真机验证，不标记完成 |
| D01 | 实现系统原生音频直出 | 关闭通道时媒体音频绕过 DerPlay | 部分：CarPlayInfo 条件声明与 MediaSession 接收门禁已静态确认；iOS 实际输出路由待设备；第二次接管：纯视频会话不主动释放共享系统音频；未证明 iOS 直出实际路由。 第三次接管：音频接收在已明确本地或浏览器路由后开启；实际系统原生直出待验收。 |
| D02 | 审查原始音频载荷透传 | 明确各协议支持能力 | 部分：接收格式静态审查；新增认证 RTP 空载荷拒绝及无效包不消耗 nonce 的回归用例，TDSCarKitCore 在当前 Linux 环境受 CommonCrypto 缺失影响未能执行；第二次接管：9 个实际能力 profile 的格式位与 12 PCM16/2 AAC-LC/3 Opus 接收格式静态对照通过，无新增高规格声明。 |
| D03 | 实现兼容设备原始音频透传 | 避免重复编解码 | 待实施或专项验证 |
| D04 | 保留原始采样率 | 避免非必要重采样 | 待实施或专项验证；接管：浏览器验证合法源采样率；Node 实际 JS fixture 通过；新增 12 种 PCM 组合 Apple smoke 待运行。；第二次接管：浏览器原始 PCM16 整数路径保留协商采样率，AVFoundation/实际输出待验收。 第三次接管：生产浏览器 JS 回归覆盖 6 个源采样率，系统最终输出仍待测。 |
| D05 | 保留有效音频位深 | 避免非必要精度损失 | 部分：浏览器 PCM16 量化精度修复，65536 样本往返通过；高位深及系统链路未验收；第二次接管：浏览器原始 PCM16 从已认证网络大端转换为本机整数，避免 Float32 中转；精度穷举 Apple smoke 待运行。 第三次接管：生产浏览器 JS 穷举全部 Int16 值通过，硬件数字输出及更高位深待测。 |
| D06 | 保留原始声道布局 | 避免非必要降混 | 待实施或专项验证；接管：浏览器验证源声道及帧布局；Node JS fixture 通过；Apple/系统输出待验收。；第二次接管：保留协商声道和交错布局，异常平台缓冲布局回退原有路径。 第三次接管：生产浏览器 JS 穷举单/双声道组合通过，最终设备输出待测。 |
| D07 | 消除重复有损编码 | 减少 AAC 等重复编码 | 待实施或专项验证 |
| D08 | 优化音频缓冲及数据复制 | 降低延迟、CPU 和内存消耗 | 部分：帧计数溢出、非法参数防护及清队列后预缓冲恢复；接管：浏览器入队前拒绝畸形包、丢弃过期本地队列；JS 测试通过。；第二次接管：绕过浏览器原始 PCM16 中间浮点缓冲，CPU/RSS/延迟实际提升未测。 第三次接管：中英文 Node 检验证实 MSE seek 退休旧音频、乱序仍以每路最大时间戳判断积压；真实时钟对照待测。 |
| E01 | 音乐播放兼容 | 启停投屏不产生非必要暂停 | 待实施或专项验证 |
| E02 | 导航语音兼容 | 系统混音及音量恢复正确 | 待实施或专项验证 |
| E03 | 原生电话兼容 | 通话、挂断及恢复正常 | 部分：显式输入流及规范化电话类型禁止浏览器转发；通话恢复待设备；第二次接管：带正数 dataPort 的 type-100 compatibility 双向能力流保持本地；不扩大麦克风准入。 |
| E04 | 第三方语音通话兼容 | 验证微信等应用音频中断 | 待实施或专项验证 |
| E05 | Siri 音频兼容 | 唤醒、麦克风、播报及退出正常 | 部分：显式输入流禁止浏览器转发；Siri 实机待验收；第二次接管：同一隐私保护阻止模糊兼容流进入 LAN；真实 Siri 仍未验收。 第三次接管：车把可隔离 Siri 音频域的程序回写回声；Swift/设备待验收。 |
| E06 | 控制中心及锁屏兼容 | 不破坏原生播放控制 | 待实施或专项验证 |
| F01 | 审查静音循环保活必要性 | 明确各输出模式实际需求 | 部分：保活与共享会话依赖审查 |
| F02 | 优化后台保持机制 | 减少额外音频干预 | 部分：第二次接管，watchdog、路由、重置和许可恢复异步合并；首次实际播放确认仍同步，Apple 延迟和设备待测。 第三次接管：和 PiP 共用原子租约快照，静态门禁通过。 |
| F03 | 治理中断后的强制恢复 | 尊重系统及用户意图 | 部分：中断期间禁止保活重启，结束策略待验证；接管：新增 shouldResume 许可门禁与过期代次防护；静态接线通过，Swift 状态机及 iOS 行为待测。；第二次接管：过期辅助音频激活凭证可取消，已认领请求完成后仍需核验代次。 |
| F04 | 优化音频会话申请及释放 | 避免重复激活及提前释放 | 部分：保活启动失败清理、先停播放器再释放持有标志；PiP 持有计数纳入现有策略回调；本轮防止流计数下溢，覆盖解除失败保留所有权供后续重试，待设备；接管：保活实例幂等租约、启动失败释放、拒绝恢复释放且保留投屏回环保护；Swift/设备待测。；第二次接管：异步恢复失败停止播放器并释放租约；视频独立停止不释放音频；真实系统行为待测。 |
| F05 | 优化断线重连资源管理 | 不残留旧音频流及失效回调 | 部分：清队列状态重置，待设备；接管：浏览器暂停和 AudioContext 中断退役旧待播队列，JS fixture 通过；真实重连待设备。；第二次接管：停止、重置和中断取消旧恢复请求；实际断线重连未测。 第三次接管：浏览器 seek 退休旧音频，PiP 迟到观察回调按身份退休；Apple 实际恢复待测。 |
| F06 | 治理画中画与播放会话冲突 | 不因画中画异常改变音频 | 部分：PiP 持有计数、停止保护与回调接线；Linux 计数测试通过，AVKit 待验收；第二次接管：PiP 异步激活一次性凭证与完成身份检查，停止的待执行任务不再干预 AVAudioSession；已认领任务仍可完成，清理按共享队列。 第三次接管：音频准备后创建 PiP 控制器，双功能同时持有时统一查询；AVKit 待测。 |
| G01 | 清理两处 `showsRouteButton` | 保留音量控件，消除警告 | 部分：专用 `AVRoutePickerView` 已负责路由选择；设置页仍用 `MPVolumeView` 提供系统音量滑块，`showsRouteButton=false` 仅用于隐藏重复路由按钮。Apple 已弃用该属性，但没有可替代的 MPVolumeView 音量滑块按钮隐藏 API；不使用私有子视图规避，暂保留并记录警告，待 UI 决策/设备验证 |
| G02 | 隔离车把控制与普通音量调节 | 减少正常音量调整误触发 | 待实施或专项验证；接管：音量域/代次、手势和 Siri 事件回写防护增量；Swift/设备待测。 第三次接管：取消已被 Siri 或配置变更退休的旧手势。 |
| G03 | 限制音量自动拨回范围 | 仅在启用且符合条件时执行 | 部分：写入前检查路由；接管：回写前检查当前音量域、中断/Siri；真实设备待测。 第三次接管：关闭回写后识别其在原音量域晚到的回声。 |
| G04 | 处理设备切换后的音量状态 | 不将旧设备音量写入新设备 | 部分：延迟回写检查路由；接管：同 UID 但音频域改变时退休旧意图；真实切换待测。 第三次接管：同音量域短暂离开再返回时隔离已送出的回声。 |
| G05 | 保护电话及 Siri 期间音量 | 不执行失效音量恢复 | 部分：延迟回写检查路由；通话/Siri待真机；接管：中断与 Siri 期间防旧写入；原映射保留，真机待测。 第三次接管：隔离 Siri 绕行和重复/无配对中断的异常事件；Swift/设备待验收。 |
| H01 | Apple Music 无损音频链路 | 确认格式及潜在降级位置 | 待实施或专项验证 第三次接管：已核对 Apple Music 来源与系统输出证据边界，受控设备待测。 |
| H02 | 高位深 PCM 接收及传输 | 明确协议及设备支持上限 | 部分：静态能力上限已核对，现有 receiver 为 PCM16；未声明或实现高位深接收，真实设备待测。 |
| H03 | 多声道音频能力声明 | 验证 5.1、7.1 等格式 | 部分：静态能力上限已核对，现有 receiver 仅单/双声道；未声明或实现多声道。 |
| H04 | Dolby Atmos 空间音频兼容 | 验证完整链路支持能力 | 待实施或专项验证 第三次接管：已记录 Atmos 音源、系统设置和接收设备对照观测项，实测待运行。 |
| H05 | AirPods 原生空间音频 | 避免 DerPlay 造成额外降级 | 待实施或专项验证 第三次接管：已区分 AirPods 空间音频系统观测与浏览器 PCM，实测待运行。 |
| I01 | 音频能力声明测试 | 开关、协议声明、音频流 | 部分：能力判定16组合通过，协议协商待设备；接管：新增 /info、媒体准入及组合回归；静态接线通过，其余待 Swift/Apple。；第二次接管：新增实际混合 SETUP、非法数字、ID 预留及能力掩码静态门禁；Apple smoke 未运行。 第三次接管：暂存失败回滚 Apple fixture 待运行。 |
| I02 | 音频数据精度测试 | 样本、位深、采样率及声道 | 部分：实际浏览器量化函数穷举及5个边界值通过；Apple端到端待验收；接管：生产中英文 JS Node 测试通过；扩展 Swift 精度/布局和 Apple PCM 穷举测试待运行。；第二次接管：整数路径、网络/浏览器字节序及生产 JS 静态/Node 门禁通过；全部采样值和 codec AVFoundation 对照待运行。 第三次接管：生产中英文 JS 全 12 种采样率/声道组合穷举通过，Apple/设备待验收。 |
| I03 | 音频会话状态测试 | 启停、中断、重连及释放 | 部分：Siri定时器及队列测试通过，Core 78/78（本轮新增音频路由 fan-out 顺序/元数据保真测试2项）；PiP 持有计数并发及幂等测试通过；共享队列1000次操作与通知代次静态检查通过；接管：新增共享实例租约/中断恢复/车把域回归；静态检查通过，Swift/iOS 待测。；第二次接管：取消票据、合并和代次的静态回归通过；Swift 并发及设备待运行。 第三次接管：统一租约 handoff、PiP 回调、车把回声回归已扩展；静态通过，Swift/设备待测。 |
| I04 | 原有功能回归测试 | 车型、BMS、视频、触控及设置 | 待实施或专项验证；接管：F04 独立聚合接入 CI；本地可运行检查见 Evidence，完整产品回归未验收。；第二次接管：新增三项独立 F04 门禁；既有候选门槛不变。 |
| I05 | Apple 完整构建测试 | 四种链接模式及 ABI 门禁 | 待实施或专项验证；接管：Apple 独立消费、codec、SETUP gate 加入 full；缺 Xcode，未运行。 第三次接管：CI 保留逐项证据，ABI parser 拒绝 simulator/Catalyst 和缺失 Xcode 验证文件，合成负例通过；生产 ABI 待运行。 |
| I06 | 真机音频场景测试 | 音乐、电话、导航、Siri 等 | 待实施或专项验证；接管：新增逐项设备验收表，NOT RUN。 |
| I07 | 原生 CarPlay 对照验收 | 听感、格式、延迟及恢复行为 | 待实施或专项验证；接管：新增原生对照验收清单，NOT RUN。 |

### 本轮浏览器输出优化
- D04/D05/D08、F05、I02：浏览器订阅需求快照、Int16 直接封包、采样率边界与失效订阅清理；本地量化测试与 Core 79/79 通过，Apple 与设备待验收。原生路径和 ABI 不变。

### Build146 Increment8（连续接管修复）
- C03/C05：`playAndRecord` 会话显式准入 Bluetooth A2DP 输出；只有当前激活确实需要麦克风时才增加 HFP 输入准入。兼容会话保留 mode/options，避免重置系统选择。SDK 26 使用 `allowBluetoothHFP`，较旧编译器使用同 raw-value 的 `allowBluetooth` 名称。
- A04/C05：路由变更日志增加系统变更原因、类别、mode/options、当前输入/输出端口类型及声道数、可用输入端口类型和采样率；不记录设备 UID/名称。
- 自动化：路由策略静态门禁、共享会话状态测试、64 组能力准入、2304 组隐私/路由决策、PiP 租约、浏览器 PCM 全样本回归通过；便携 native link smoke 通过（Linux Foundation/边界 warnings 不作为 Apple ABI 证据）。
- 未解决：CarAudio 仍不能从公开 `AVAudioSessionPortDescription.portType` 可靠区分虚拟与物理 CarPlay；本机虚拟 CarPlay 场景中音频回环与 iPhone 扬声器输出存在已记录的 iOS 会话冲突，不能宣称已修复。Apple Full、iPhone/车机真机验收未运行。


### Build146 Increment9（HFP 准入所有权清理）
- 修复 Increment8 的状态残留边界：兼容 `.playAndRecord` 会话保留旧 `categoryOptions` 时，之前由投屏所有者加入的 HFP 准入可能在后续无麦克风激活中残留。
- 现在通过平台无关的 Swift 状态机仅追踪本所有者实际新增的 HFP bit；状态变更在 setCategory 成功后提交，失败不会误删其他宿主后来加入的选项。后续无麦克风双工激活只移除自己新增的 HFP，保留 A2DP、现有 mode/options 及其他宿主原先拥有的 HFP。
- 增加源码回归门禁；策略静态检查、Swift parse、共享队列/中断/票据、64 组能力、2304 组隐私路由、PiP、浏览器 PCM、车把、配置、引擎来源与 Linux portable link 全部通过。
- Apple Full、iPhone、A2DP/HFP、物理 CarPlay 与虚拟 CarPlay 真机仍未运行；CarAudio 虚拟/物理识别及虚拟路由无声问题仍阻塞。详见 [Increment9](F04-TAKEOVER-INCREMENT9.md)。

Increment14: conservative HFP lifetime across playback/capture overlap; retirement eligibility only after successful full-session deactivation. Host preflight mode/port policy tested independently. No live receiver readiness or dynamic capability negotiation implemented. CarAudio silence remains open.

### Increment15 evidence (revised F04 numbering in TASKS)
Same-device audio admission now requires the implemented browser audio sink selected by the user, or an existing required instrument exception. Remote receiving is preserved. CarLife is documented as video-only; do not redirect received same-device audio to the local system route for video-only outputs. This is a preflight policy, not proof of actual connected readiness. Browser subscriber epoch invalidates pending PCM on subscription-set transitions; the existing run/media generation guards remain. Actual Apple route behavior and dynamic protocol capability changes are unverified.

### Build146 Increment16
- N03/N04/K06: bound pending browser PCM work to 32 packets before network queue dispatch; discard after 250 ms queue age; release reservations even on retired subscriptions/media. Actual extracted Swift fixture tests saturation, expiry and recovery.
- J/privacy: remove persistent route UID and port name from provider diagnostics, retain port type and channel count. Provider source revision and lock updated.
- Eight local regression scripts passed. No live declaration/withdrawal, Apple Full or physical device acceptance; queue thresholds require real device tuning. No claim of silence resolution.

### Build146 Increment17
See TASKS: global/device preference UI separation (96 Swift combinations), independent browser viewer admission epochs and per-stream browser format/clock retirement. Ten local regression scripts pass; Swift parse and provider lock pass. Live LAN smoke needs a running receiver; invocation without host exited 2. No live protocol declaration/withdrawal, Apple Full, device acceptance or claim of silence resolution.

### Build146 Increment18 — P0
Browser audio preflight is now tied to an actual capable WebSocket handshake before provider construction. Timeout starts video-only; stable sink changes request a fresh source run using the existing bounded foreground restart path. No claim of in-session dynamic RTSP update or device acceptance. Added paired Ninebot preference identity and actual AVAudioSession activation ownership guard. See TASKS and evidence; provider revision and public ABI unchanged. Forced instrument exceptions, other device identities, background restart and real system-route behavior remain open.

### Build146 Increment20
Browser native/forwarded audio, CarLife and automotive EasyConn now use actual receiver readiness before the immutable source declaration, with bounded video-only fallback and debounced fresh negotiation. Native CarAudio suppression removed in local provider revision checkpoint20; device loopback remains an acceptance gate. Media reset retires native graph/capture; owned duplex category is retired only after full session retirement. See TASKS and local provider review.
