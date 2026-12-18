# F04 接管检查点 — Build145 开发中（非正式候选）

恢复基线：7169f21326d3df1327e16f238af3578037bd3dd4，原始 Build144：7655ffef。五分卷重组、全部 CRC/SHA256、完整 Git clone 与 fsck 已验证。未改变产品版本号；未经 Apple full 和设备验收，不以本检查点作为正式 Build145、可安装 IPA 或完整交付。

## 六线合并内容

- **协议/宿主准入（B01–B06/D01/I01）**：ReceiverConfiguration.effectiveBrowserAudio 统一音频声明及回调准入，收到矛盾配置（音频关闭或无浏览器端口）不再声明浏览器音频。保留用户音频开关及既有强制车型。新增实际 /info 配对比较和禁用音频 SETUP 媒体层测试；并未改写 RTSP 错误处理或声称混合 SETUP 在真实 iOS 可自动协商。
- **浏览器数据路径（D04–D08/F05/I02）**：前序直接 PCM16、原生路由绕过浏览器不改。浏览器先验证包头、源采样率、声道、样本数、时间戳再入队；过期本地积压、暂停/AudioContext 中断时的旧音频不再播放；保留视频时钟及既有同步/缓冲阈值。中英文版本 1.0.6。实际 JS Node 测试（Web Audio doubles）在旧代码上复现错误、新代码通过。修复 Swift 浏览器回归 fixture 以适配实际量化/布局/订阅判定。Apple codec smoke 扩展所有 12 种现有 PCM16 协商组合、每声道 65,536 样本，验证来源字节序、采样率、声道与 Float32 精确性；尚未运行。
- **会话及后台/PiP（C04/F02–F06/I03）**：补回基线丢失的共享辅助音频激活函数，投屏准备函数与返回类型补齐 NativeBoundary 跨模块可见性（新增/恢复公开入口，不移除原有符号，SDK 契约、ABI epoch 1 配置不变）。保活启动前安装带代次的监听；失败及停止先停播放器、释放实例租约，辅助释放不清除投屏回环保护；系统拒绝恢复时 watchdog、路由或孤立结束通知不再强行恢复，释放保活租约；新的配对许可或新的保活请求可恢复。同步启动仍需 Apple 检查回调/延迟；真实 .carAudio 不可仅凭类型区分虚拟与物理。
- **车把/电话/Siri（G02–G05/E03/E05）**：对当前输出/输入端口、类别、模式、选项及事件代次核验，隔离失效的音量回写、旧手势和 Siri/中断中的自动拨回；现有动作映射与 Siri 临时路由 Home/Back 保留。实际 iOS KVO/车机控制、音量恢复效果待设备。
- **工程集成（I04/I05/T03/T04）**：前序 b149931 将 CarPlayAudio 会话操作迁入 shared owner；旧本地 provider lock 未更新，阻塞候选门禁。逐字节复核确认唯一变化文件为 CarPlayAudio.swift（旧 e089b136…，7169f21 中 8e481ddf…）；数据、认证、解码、回调和 stop 仍为原实现。Adapter、清单及固定上游快照未变。登记已审核的本地集成 revision derplay-f04-audio-route-checkpoint（provider unit 0e92abeb9e488a03c4847306d4b841a32f53e56ac7bb31ce6abd45bae45d5d6f），保持远端 upstream commit 和 Revision 历史语义；不是新的上游发行。SourceMap/IntegrationLedger 按复核的具体目标字节和实际声明位置重绑，未改变来源、disposition 或门禁。Provider 的本轮源码保持 7169f21 原样；交付含自 Build144 的 provider patch 供上游审查、不得重复应用。
- **自动化/真机（A05/I01–I07）**：独立 F04 聚合脚本 bash Tools/test_f04_regressions.sh OUTPUT_DIR [--apple] 收集每个 gate 的 exit code 和日志，任一失败阻止候选通过；接入 quick、四模式 full 的 standalone 专项及架构工作流。Apple 模式增加独立 iPhoneOS shared 模块消费者编译、codec smoke 与实际媒体 SETUP。四种链接、原有产品、ABI、来源和历史 provider 门禁一律保留。

## 可声明范围

当前 Linux 无 swift/swiftc、Xcode、plutil；不具备 iPhoneOS 编译、iOS 路由、真机、真实车辆或跨工具链条件。Python/Node fixtures、静态源码检查、审计、synthetic ABI 测试不等于 Apple 产物。详细本轮命令、实测结果及失败见交付 Evidence；所有新 Swift 测试未运行。设备测试必须在停车状态下进行；不收集音频内容、身份、位置或凭据。

没有验证任何新 codec/高位深/多声道/Atmos 能力；原样压缩数据只有目标协议明确支持完全相同编码、配置、时钟和权限时才可透传。现有协议仍为 PCM16 8/16/24/32/44.1/48 kHz 单/双声道、AAC-LC 44.1/48 kHz 双声道、Opus 16/24/48 kHz 单声道。原生直出的实际硬件路线、系统重采样与空间音频由 iOS 决定，不从本地模拟推断。正式放行仍执行 [F04 真机清单](F04-DEVICE-ACCEPTANCE.md)、VALIDATION 及 71 项总台账。54 项无设备闭环项被标记完成。

## 接续

先在授权 Apple Silicon full（Intel 备用）验证实际编译、公开符号、独立 provider 替换、四种链接和 IPA 候选门禁；核对每项诊断并补足 Swift/Apple 测试。再按同一设备、同一来源、同一设置做 Build144/当前候选/原生 CarPlay 对照；保护所有既有功能。未授权推送、发布、签名、安装，离线检查点不可直接部署。

## 本轮提交与来源回归

首轮源码集成提交 d990f4c016c1af4ac8aa076fcc38076f4831cd8b。该提交的来源文件 disposition 检查通过，但严格声明门禁暴露了前序 AudioStream.swift 内容修改后四个相同签名 initializer 的歧义，以及本轮 keep-alive setHolding 拆分后旧锚点未映射。依据三份固定上游 zip 和当前源码逐一精确定位 PCMFormat / ReceiverAudioFormat / AudioStream / MicrophonePacketizer 四个初始化器，及 setHolding → acquireAudioLease / releaseAudioLease 的实际拆分，新增 15 个带 origin/target hash 和声明行的链接（两个历史来源各五个，候选来源五个）。保留零歧义、零过期声明的门禁；历史 reviewed-link 数由 575 增加至 585。复验 13 个 provenance 单元测试通过，严格候选声明门禁和本轮最终证据单独随交付保存。

当前 Linux 已实测生产中英文浏览器 Node 回归、三项宿主静态专项、投屏策略、来源快照/Provider 锁/活动 revision、所有权、synthetic ABI / interface 门禁、6 个 native artifact fixture 和引擎 revision fixture。未执行 Swift 运行时、四种真实 Apple link、IPA 签名/真机/真车；quick 与完整 F04 汇总按规定失败关闭（缺 Swift），生成工程图受 plutil 缺失阻塞。完整日志以实际提交的 Evidence 清单为准。
