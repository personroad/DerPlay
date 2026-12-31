# Build272 — 浏览器刷新率报告与自动重启准入

基线 Build271 `168c05c5893e33af951f9363aeb0faf395be9b09`。原ZIP及全部固定文件和源码SHA256校验通过。用户上传的Intel Full Run 52986988526真实日志（build-logs内60份状态全部exit_code=0，真实Apple CoreMedia负向控制-12707与生产样本生命周期标记）及设备诊断第60751行起9507行（-12707=0，24次视频提交显示层），作为Build271历史阶段证据，而非Build272验收。原始文件SHA见交付Evidence/Build272-tests/baseline-evidence.log；不重新打包包含私人设备信息的诊断。

## 新的开发任务（用户确认）

保持原38项正式任务、原八项优化及保护决定，以下为新增执行清单，不是替换正式任务。按小步增量方式，本轮只执行第一项，其他项目保留待处理。不得强制统一时钟或恢复取消项目。

| ID | 优先级 | 任务 | 关联 | 当前状态 |
|---|---|---|---|---|
| NEXT-01 | P1 | 浏览器刷新率波动及频繁自动重启审查 | CAP-03、CONN-02 | Build272源码修正及本地定向通过，待Apple/真机 |
| NEXT-02 | P1 | CarLife音乐突发输入及PCM缓冲延迟优化 | AUDIO-02 | 待开发，先确认原生流时序及最小连续播放缓冲，不直接删除必要等待 |
| NEXT-03 | P1 | 通用亿连114拉帧及视频队列积压优化 | VIDEO-02 | 待开发，不影响专用车型，保留协议FIFO/关键帧/NO_FRAME |
| NEXT-04 | P1 | 亿连实际发送帧率及限制机制审查 | VIDEO-03 | 待审查，区分配置/直通/兼容转码/实际输出，不为数字一致强制丢帧 |
| NEXT-05 | P2 | CarLife原生动态帧率请求研究 | VIDEO-03 | 有条件，须真实协议依据，不伪造成功回复 |
| NEXT-06 | P2 | 亿连主动探测及车机连接机制审查 | CONN-01 | 待审查 |
| NEXT-07 | P2 | Siri及通话期间后台保持恢复 | AUDIO-03 | 待审查，保护Build018 |
| NEXT-08 | P2 | 关键帧恢复请求必要性审查 | VIDEO-02 | 待审查，保留必要恢复 |
| NEXT-09 | P2 | Windows IPA下载超时及EOF优化 | WIN-02 | 待审查，保留校验及安全边界 |
| NEXT-10 | 验收 | Build261与Build271实际性能对照 | PERF-02 | 待真实设备配对测量；Build269工具仍固定261/268，不可直接使用旧模板作为新对照，另行更新并验证工具后测量 |

## 本轮修改

源码 `App/DerPlay/UI/ReceiverViewController.swift` 的 `adaptToPrimaryScreen` 原对同一屏幕报告中超过4%的刷新率差异直接重启。浏览器 `measureRefresh` 是约1秒requestAnimationFrame回调频率估算，非证实的物理模式变化。诊断行61274、61448、61651、65847、66114记录五次重启，含两次编码切换、三次单独FPS变化。新增纯判断 `browserRateRequiresRestart`：仅正值、自动设置，且首次/不同屏幕配置或实际尺寸/编码变化时，把刷新率差异纳入重新协商原因；同一屏幕配置的单独刷新率差异不触发自动重启，继续保存真实报告，用于下一次选用该屏幕的协商，不硬编码60，不主动动态改变原生FPS。屏幕profile key是兼容提示而非物理设备身份；同配置的真实刷新率改变也延后应用，这是本轮选择的稳定性边界。未新增定时器、缓存、UI设置或协议字段，未改现有尺寸/编码准入、启动代际、后台保持、通话保护、用户设置暂存/手动批量刷新、音频和视频封包代码。用户真正的配置改变仍由蓝色按钮应用；未新增蓝色按钮状态。原生CarPlay协议不变。

测试 `Tools/test_browser_rate_adaptation.py` 抽取实际Swift准入函数和适配方法，由记录型宿主验证176组合及日志两组序列5次条件变为2次编码变化；不是设备运行结果。并入既有 `browser-media-compatibility` 门禁，22项独立门禁和19项F04定义不变。实际 `test_browser_rate_adaptation`, `test_browser_media_compatibility`, `test_browser_screen_adaptation`, `test_actual_display_probe`, `test_browser_foreground_recovery`, `test_browser_audio_restart_budget`, `test_connection_settings_layout`, `test_pending_vehicle_title261`, `test_derplay_build_version`, `test_system_audio_fallback` 共10项退出0；Swift语法和git diff检查通过。额外 `test_native_input_policy.py` 外层执行超时、无可靠退出码，未完成，保留输出；未执行完整媒体/F04/22项或Apple SDK测试。不得把Build271历史成功算作272。待实际同屏重连/波动、尺寸/编码改变、手动帧率、后台/通话及外部模式保护验收。保留CarLink、两轮车、BMS、系统音频回退、首页及设置冻结决定；无远程推送。
