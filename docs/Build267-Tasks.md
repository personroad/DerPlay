# Build267 — 通用亿连导航尾包事件等待（优化顺序第6项）

基于 Build266 `e5ed6ccf43f0700dbd02bfe9da9718f23d6101f6`。本轮仅实施第6项；原38项正式任务完整保留，AUDIO-02仍为部分完成，不因源码阶段优化提前销项。

## 八项优化进度

| 顺序 | 优化任务 | 正式任务 | 状态 |
|---|---|---|---|
| 1 | 浏览器PCM16批量封包 | AUDIO-02 | Build262源码实施及定向回归通过；Apple SDK/真机待验收 |
| 2 | 浏览器视频双份数据及GOP缓存 | VIDEO-02 | Build263源码实施及定向回归通过；Apple SDK/真机待验收 |
| 3 | 重复NAL解析及中间复制 | VIDEO-02 | Build264源码实施及定向回归通过；Apple SDK/真机待验收 |
| 4 | CarLife视频封包精简 | VIDEO-02 | Build265源码实施及完整协议包/像素等价通过；Apple SDK/真机待验收 |
| 5 | 本机CoreMedia缓冲区复制优化 | VIDEO-02 | Build266源码实施及真实码流等价通过；Apple SDK/真机待验收 |
| 6 | 通用亿连导航尾包轮询优化 | AUDIO-02 | Build267源码实施及定向Swift端到端回归通过；Apple SDK/真机待验收 |
| 7 | 实际媒体时序及原生时间戳审查 | VIDEO-03 | 下一项；必须依据真实协议证据，不虚构原生PTS |
| 8 | 音视频延迟、CPU、内存及功耗实测 | PERF-02 | 待实际设备 |

## 实际实现

- `LinkOptions.eventDrivenNavigationTail` 默认false；`EasyConnPxcBridge` 按既有 `rawGenericCanvas` 标识显式设置。标识由原 `onGenericNegotiation` 是否存在决定；NativeReceiver仅为 `MotorcycleProfile.usesGenericEasyConnMedia`（`.easyConnGeneric`、`.automotiveEasyConn`）创建该回调。命名专用仪表及其它非通用路由继续原5ms轮询，未修改车型配置或车机协议字段。
- `LinkSession.waitForNavigationWriter` 在同一session锁内检查存活、connection对象、type-1 token、retiring、failed、writing；已空闲时立即取得最终nextWriteAt，仍写入时登记单个CheckedContinuation。不在锁内await，不另建任务、媒体队列或定时器，不丢失注册之前的完成事件。
- 现有writer在 `try await conn.stream.write(frame.encoded())` 返回/抛错、释放原FIFO写锁、更新原采样时钟/统计与writing状态后，才通知等待者。写失败返回nil；通用导航writer在进入写入前异常结束时也清理并通知。连接结束和会话shutdown取消等待；token、source与连接检查仍在原来的边界执行。此处是本机传输完成，不是车机收到、解码或播放的ACK。
- 保留导航完整20ms PCM切片、最后不满一包的PCM、样本时钟等待、同源退役期间追加、原缓存上限、type-1 STOP与原token；已失效source不再发送余下PCM。保留type-4通话抢占、迟到音乐拒绝、音乐/导航独立逻辑、原PXC格式、音频协商、加密及写锁。原350ms空闲TTS退役检测是另一机制，本轮不变。
- 未修改POSIXTransport、PCM内容、采样率、声道、音视频协商、CarLink、两轮车专用配置、BMS、Build018回退及首页/设置。保留Build262～266成果。

## 测试边界

本轮直接编译完整EasyConn Swift Core并执行实际LinkSession与PXC协议端到端测试；人为阻塞/放行/失败通过内存ByteStream夹具注入，不能冒充物理车机。未执行完整Xcode/iOS编译、实际Windows环境或真实车机导航听感与性能验收。未测量实际延迟/CPU/功耗改善，不远程推送。

## 实际测试结果

- 新增7项导航专项XCTest：写入阻塞及尾包、同源追加和重复STOP、空闲先完成、写入失败、source失效、断连与shutdown、导航与通话抢占，以及专用默认路径对照（同源追加/重复STOP为同一测试覆盖）。最终含原音乐/导航ACK和通话所有权测试的定向9/9通过；首轮8/8通过（当时尚未加入导航和通话并发测试）。LinkEndToEndTests全40项通过。
- 完整Core首次170/171；`testADropWhileBonjourListedTheDashIsASystemPolicyNotPrivacy` 失败，日志显示Bonjour结果返回前先触发本地网络权限分类。Build266单项及同组10项、Build267单项复测均通过。未修改该测试或发现逻辑，完整Core复测171/171通过（退出码0）；首次失败原因尚未确定，保留记录，不宣称已修复该问题。
- 实际Core包含Linux POSIX传输回归。原通用路由、音频采样时钟、Build018系统回退、透明转发、App/Widget版本、身份、当前架构检查、Bridge Swift语法均通过。额外尝试的历史 `verify_architecture_ownership.py` 因基线已无 `Architecture/ownership.json` 未能执行（保留日志），改用当前有效 `test_build001_architecture.py` 通过；未修改架构清单或恢复退役目录。
- 本机传输写入完成不等于车机已播放；物理车机及完整Apple SDK验证仍待执行。原38项任务和已取消/冻结决策不变。

## 下一步

Build268 按既定顺序实施第7项：实际媒体时序及原生时间戳审查。区分协议真实原生PTS、RTP时间戳及本机接收/Host Clock；无真实证据的字段不虚构，不引入新的时钟、等待或重协商。第8项真实延迟、CPU、内存和功耗须设备测试。
