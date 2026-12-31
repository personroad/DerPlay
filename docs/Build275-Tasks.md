# Build275 — 通用亿连实际帧率及限制机制审查（NEXT-04 / VIDEO-03）

基线 Build274 `19c8a1313c6d8b02183e347563745debf0c2cc77`；已校验原ZIP SHA256、3605项交付文件、1110项跟踪源码及完整Git历史。继承原38项、此前8项优化及新阶段10项任务；未恢复取消项、未改首页设置、未推送远程。NEXT-04完成源码审查、局部去冗余及声明边界修正，待Apple SDK/Full及真机验收。

## 一、实际历史证据

来源 DerPlay-diagnostics-3.txt SHA256 `47efe458e9e34589479647ed1d018f5666d43cb9a1a0d73d7ad5a28f19757dc6`，仅第60751至70257行Build271段。三条REQ16（68576/68853/69142）均为1080×2340、fps=0、wantEncoder=2、len=204；原生启动（68587/68863/69155）均声明1080×2340@60 H264。69187/69188显示明确FPS unknown、兼容编码目标30 FPS/3 Mbit/s。69505，5秒窗口，233次TCP完成、46.6 in/out FPS、4.73 Mbps、0空拉帧/0丢弃、队列峰6、等待最大138.1ms、写入最大5ms。24个EasyConn适配层passthrough/targetFPS=30窗口中8个inFPS>30，最大52.2（69673）；与Build274审计的PXC层最大49.0入队、46.6本地发送不同阶段。不同窗口及分母，不计算跨层丢帧率。源动态内容、114节奏及终端实际呈现不能由协商数值推断；Build271没有Build274新增的handled114及完成至下一处理的遥测字段。原始诊断有私有数据，不复制进交付包。

## 二、实际帧率语义

- `ConfigCaptureRequest`：REQ16偏移4的i32 wantFps，字段短缺按0解析但description区分missing，正值保留至VideoCanvas.requestedFps，0/负值为nil。RLY17只有encoder、宽高和扩展标志9字节，不携带FPS。正值也是请求证据而非硬件最大解码能力。无车机动态修改成功的证据。
- `EasyConnPxcBridge.peerVideoReport` 仅返回已确认画布及正请求（未知为0）；`explicitlyRequestedFPS` 未知为nil。`negotiatedVideoFormat`/`mediaSize` 的30是兼容默认，正值被1…60约束，仅用于原兼容参数选择。没有把兼容默认写回真实报告。
- `ReceiverViewController.planDisplay` 中通用自动模式采用60本地回退（有真实正请求则原策略匹配）；手动30/60为所选最大值；`configureDisplay` 只在选中值与原始报告一致且1…60时保留rawFPS；`ReceiverConfiguration.applyingEasyConnNegotiatedCanvas` 是同机自动画布启动前的再次选择。`CarPlayInfoBuilder` 的声明字段读取 rawFPS ?? maxFPS，声明不代表实际恒定产帧。
- `CfmotoProfile.genericMediaPolicy` 使用兼容size.fps及手动预算选择备用编码参数；缺失peer请求时为30 FPS/3 Mbit/s。`GenericEasyConnH264Relay` 通用直通只以正peer请求/非自动的手动上限之较小者作为原有速率参考，不以备用编码帧率或码率判不兼容。持续两个>=1秒窗口实测速率超过参考值的115%仍沿用原兼容回退，不是每帧严格限速器。专用分支原帧率、码率及GOP策略不变。正请求超过60仍保留原有证据处理与兼容声明包络，不将其当作可用120FPS能力。
- `coreOwnsGenericPulls` 直接提交兼容H264至单一FrameQueue，工作者等待实际请求/检查连接及关键帧，不走后面的encoder间隔；每114返回一帧或200ms无帧后NO_FRAME，保留真实写入完成。因而30/60/46.6并不矛盾。未发现通用自动未知请求的固定30FPS发送限制，不删除真实114、帧/字节限制、IDR恢复或必要转码帧率。

## 三、本轮生产修改

1. `EasyConnVideoOutput.swift`：初始化时一次性计算nativeRateLimit（正peer/manual最小值）；没有明确上限的通用直通跳过原私有一秒速率/字节计数及超限计算，因为在此条件下原overBudget恒false。真实窗口telemetry及原兼容性检查、NAL、FIFO/GOP、实际请求及TCP计数保持。存在明确参考时保留原15%容差、连续2个窗口及不兼容回退；专用旧逻辑不变。没有增加等待或帧率节流。
2. 同文件：通用直通启动日志区分peerRequestedFPS、nativeRelayReferenceFPS、fallbackEncoderFPS/Bps；已有5秒报告用同义字段，实际inFPS/outFPS保持。兼容转码及专用日志仍原targetFPS/Bps；格式通过原report autoclosure延迟至真实报告，不增加逐帧日志或计时器。reference是判断参考而非车机已证实上限。无上限显示none，未知peer显示unknown。
3. `ReceiverConfiguration.swift`：发现既有同机预检对手动30与真实60报告计算maxFPS=30后仍设置rawFPS=60，导致CarPlayInfoBuilder选择60、与当前选择不一致。仅 `.easyConnGeneric` 预检在请求值!=selected maxFPS时不启用rawFPS覆盖；正的精确选择值保留（24/25/53等），未知仍nil，原peer报告和缓存不改变。汽车亿连/专用车型原有行为不改，此处原同类策略仅作为待独立审查边界。没有改UI、RLY17、通用自动60回退、手动配置选择机制或其他原生协议。

## 四、测试与限制

- 10项定向脚本最终退出0：test_generic_easyconn_canvas_preflight（130组实际方法的30/60和-1/0/1…60/61/75/120选值/声明组合，汽车旧策略保留；原画布与准入断言保留）、test_peer_report（12组实际REQ16字段解析、0/缺失与正值、9字节RLY17和真实accessor）、test_generic_easyconn_h264_relay（30 FPS Baseline/Main/High各90帧及60 FPS各180帧，合计810帧原/转发像素哈希一致；directSubmit字节等价、每组28个peer/manual参考组合、未知值无伪造限帧、明确请求/手动超限回退及专用保护）、test_derplay_easyconn_generic、test_easyconn_single_video_queue、test_easyconn_video_pull、test_derplay_build_version、test_recovery10_video_menu、test_easyconn_audio、test_system_audio_fallback。
- 首次扩展peer_report夹具漏编译现有Link/Transport.swift，编译失败；补齐实际依赖后通过，保留失败记录。首次canvas夹具Python字符串转义警告已修正并复测。初次10项及更新后复测完整日志均留存。Swift生产文件语法检查通过；git diff --check通过。REQ16及canvas fixture执行真实提取的方法和解析器；H264使用真实FFmpeg生成/解码，但Linux用已知尺寸替代CoreMedia画布查询，不是Apple SDK/设备实际解码。实际60 FPS指生成流及测试时钟，不表示真机测得60。原22/19门禁定义及工作流未修改；peer_report及canvas新增断言已在既有独立门禁，真实码流测试为本地定向测试，未新增CI门禁。
- 当前Linux Swift 6.2.1；没有Apple SDK、实际Apple设备/车机/Windows OS。未执行完整Core套件及Full工作流，未生成IPA。未声称帧率/延迟提升或解决133帧丢弃；尚需Build275真机原生选择、手动上限、114速率及车机呈现证据。

## 五、新阶段10项任务

| 编号 | 状态 | 当前证据 |
|---|---|---|
| NEXT-01 | 源码阶段 | Build272浏览器刷新率重启准入 |
| NEXT-02 | 部分 | Build273音乐空唤醒/计划额外等待；实际最低缓冲待验 |
| NEXT-03 | 部分 | Build274取消无效pull超时/实际114遥测；积压改善待验 |
| NEXT-04 | 源码阶段 | Build275语义审查、去无效统计、标准通用手动声明修复及真实码流等价；真机待验 |
| NEXT-05 | 待协议证据 | CarLife原生动态FPS请求（不伪造成功，不强制丢帧/重编码） |
| NEXT-06 | 待执行 | 亿连主动探测及连接 |
| NEXT-07 | 待执行 | Siri/通话后台保持恢复 |
| NEXT-08 | 待执行 | 关键帧请求必要性 |
| NEXT-09 | 待执行 | Windows IPA下载超时/EOF |
| NEXT-10 | 待真机配对 | Build261与Build271性能对照 |

VIDEO-03继续黄色；原动态能力未全部取得协议与设备证据。下一项NEXT-05仅按已有CarLife真实20 FPS请求审查字段、协议及原生调整接口；无依据则保持现有不成功回复策略，不为产生新版本强行改生产行为。原38项任务、冻结首页/设置、取消项、CarLink、两轮专用/BMS、Build018系统音频回退及Build262至274已验证优化保持。用户执行菜单6/7；真机核对peerRequestedFPS、nativeRelayReferenceFPS、fallbackEncoderFPS、inFPS、handled114、outFPS及实际画面，无额外强制帧率或转码。
