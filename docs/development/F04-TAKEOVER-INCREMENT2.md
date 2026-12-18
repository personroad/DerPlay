# F04 第二次接管增量（Build145 开发中，非正式候选）

从 `5d041eb` 继续，实际源码提交 `f1f2fa0c0daa3fd862e14db01b34b996a1c6bfbb`。此前 7169f21、Build144 和全部功能/54 项验收保留。此次没有签名、发布、安装或升级 ABI epoch。

## 源码改动与验收边界

- **B04/B05/D01**：`CarPlayMediaSession` 先解析完整 SETUP 批次、检查 event readiness、数字字段/格式、验证屏幕 ID 及容量，再分配资源。无效或禁用音频的批次仍全部失败，无部分成功应答；不因失败的后续成员提前替换主/副屏、消耗 ID 或停止旧音频。原有 RTSP 整请求失败策略不改。这里只证明验证阶段无媒体分配副作用；套接字/解码构造失败时应用阶段并非事务，实际 iPhone 重协商仍待测。纯视频会话不结束共享系统音频；曾创建音频的会话仍按原逻辑清理。
- **A03/D02/D04–D06/D08/H02/H03**：仅已允许浏览器的已认证原始 PCM16，网络大端样本转本机 `AVAudioPCMBuffer` Int16（交错），检查实际格式、采样率、声道、stride；原有浏览器小端 PCM16 协议及帧大小不变。不再经 Float32 中间归一化；平台布局或分配不可用，回退旧浮点路径。原生播放图及 AAC/Opus 解码保持不变，未宣称压缩码流透传、重采样完全消除或性能提升。静态格式对照为 9 个声明 profile / 12 PCM16 / 2 AAC-LC / 3 Opus；PCM16 BE 协商诊断明确，未知位深不推断。
- **E03/E05**：真实 /info 声明 type-100 compatibility 可双向，正数 dataPort 但无显式 input 的情况保持本地，不新增麦克风准入；type-101 兼容、media/alert 等已知输出流不变。已有电话/Siri/明确 input 保护不变。此为隐私防护，非第三方电话/iOS 实际兼容结论。
- **F02–F06**：`BackgroundKeepAlive` 的恢复由 main 同步等待改为异步共享 renderQueue，合并重复恢复；停止、中断开始、重置取消旧一次性凭证，失败停止播放器再释放租约。`CarPlayPictureInPicture` 在已退休待执行请求上跳过会话激活，回调校验票据身份；已被队列认领的激活仍可能完成，按已有序列释放与代次保护。首次保活同步启动继续保证真实 play() Bool 及前景路由顺序，尚需测延迟、可能的阻塞与 iOS 会话交互。无虚拟/物理 carAudio 身份新假设。
- **I01–I05**：实际媒体 smoke、新增全部 12 种 PCM 组合（每声道 65,536 个样本）、实际 AVFoundation 格式/压缩解码对照、真实 Swift 路由/票据测试；`test_f04_regressions.sh` 保留原门禁，新增 media-preflight、browser-native-pcm、audio-privacy。静态/Node 通过不等于 Swift/Apple/真机通过。活跃 Provider revision `derplay-f04-audio-path-checkpoint2`，源事实绑定源码提交、更新字节锁与 46 个原有来源目标、4 个 ledger 记录；候选严格声明门禁仍要求零歧义/未映射/陈旧声明。

## 待验收

当前执行器缺少 Swift、Xcode、Apple SDK 和真机。实际 iOS 原生音频路由、电话/导航/音乐/Siri/控制中心/车把/特殊车型、空间音频/无损能力、四链接模式 ABI 以及性能对照全部保留；无新硬件实测关闭项。候选放行仍执行 [原验收表](F04-DEVICE-ACCEPTANCE.md)、[VALIDATION](VALIDATION.md) 和 71 项总台账。详细执行结果见本次交付 Evidence，不以源码数量或测试 fixture 数量作为任务完成率。
