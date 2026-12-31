# Build270 — CoreMedia及Intel Full回归专项修复

基线 Build269 `3d4f58c60145146e07eee5eb95ab7b0dcc883c3f`。依据用户上传 Intel Full Run `52967419074` Attempt1 (macos-26-intel) 与实际设备诊断。基线 Xcode 构建/IPA生成成功，但 Full 失败；不能把 Build269 的编译成功或设备日志当作 Build270 验收。

原始证据文件 SHA256（不重复打包包含设备信息的原始诊断）：
- `DerPlay0.9.9bulid269-Intel-Full-52967419074-Attempt1-20261231-211025-071d9e-Logs.zip`: `197cbecf90d1a9bd165c9c26ff0f2b54631d321594b8cc123751d12fd888f5be`。
- `DerPlay-diagnostics-2.txt`: `76e4005530dd54619ba650c9bbbde85175ac8eb848e7f1c702fb4b24e01f5677`。Build269 标记在第57567行，实际出现2308次 `无法访问连续视频缓冲区（-12707）`。这是 Build266 直接填充优化引入的真实运行回归，而非原生编码或CarPlay连接失败。
- CI 原日志 `Artifacts/DerPlay-build-logs-attempt-1/media-tools.log`：签名通过后 `lipo -verify_arch x86_64 <binary>` 退出1；`build011-media.log`：Linux夹具 `kCFAllocatorDefault=0` 与真实 `CFAllocator` 冲突；CarLife视频门禁缺FFmpeg；`f04/4/capability-admission.log`：旧toggle断言失败。原始文件由用户保留。

## 修改及边界

1. `App/H264Surface.swift` 创建最终 CMBlockBuffer 时使用 `kCMBlockBufferAssureMemoryNowFlag`，Apple 官方文档明确要求立即分配。保持连续容量检查、原生格式、Host Clock、CMSampleBuffer、直接写入及原FIFO；不恢复完整临时Data。将原样本准备代码提取为私有方法供真实API测试复用。成功创建样本后才解除等待关键帧；样本准备失败复用原恢复机制、清理依赖队列、请求随机访问帧，连续失败按既有0.5秒恢复节流限制，未新增定时器或协议字段。无需修改首页、设置、协议协商或任何其他生产媒体源文件。真实恢复仍需设备验证。
2. `Tools/test_coremedia_direct_buffer266.py`: Linux仅定义替身并模拟延迟分配，负向控制 flags=0 复现 -12707；Darwin分支真正导入 CoreMedia，调用生产 `makeFormat` 与 `prepareVideoSample`，从返回的CMSampleBuffer复制测试字节，检查真实样本大小、格式、PTS有效性及内存生命周期；Darwin必须输出真实CoreMedia标记，不允许退回Linux替身。该测试在现有Build011门禁内，不增减CI门禁。Apple接口测试已编写，未在当前Linux执行。`test_preview_format_recovery.py` 直接执行生产错误门控分支，替身恢复记录器验证失败后拒绝依赖帧、重复错误节流、下一关键帧恢复。加入现有Build011门禁。
3. `Tools/prepare_ci_ffmpeg.py`: 保留Evermeet签名、固定9.1及Intel x86_64要求。进一步核实 macOS lipo 手册：输入文件必须位于 `-verify_arch` 之前，旧调用违反参数顺序。修正为 `lipo <binary> -archs` 与 `lipo <binary> -verify_arch x86_64`；输出真实slice、错误架构拒绝、输出命令错误，macOS PATH中既有工具也先验证架构。未证明原下载文件的实际架构错误，不换下载源、不绕过签名、架构或真实编解码检查。缓存key更新v2，不改变三Job/单Mac/现有门禁数量。Apple平台实际下载及工具运行待复验。
4. F04 `test_audio_capability_admission.py` 更新旧静态断言，以实际Build260后的音频开关和真实暂存事务结构编译测试取消、恢复原值、take及批量生效；原音频能力准入32组合测试保留。未修改用户设置代码。
5. App/Widget版本更新270，更新中英文变更记录。其他生产文件未修改，保留Build262–269其他源码优化、原38项正式任务、CarLink、专用车型/BMS、Build018完整系统音频回退、原生CarPlay协商、首页/设置设计。无远程推送。

参考：Apple `https://developer.apple.com/documentation/coremedia/kcmblockbufferassurememorynowflag`；macOS 26.7 lipo 手册 `https://man.freebsd.org/cgi/man.cgi?apropos=0&manpath=macOS+26.7&query=lipo&sektion=1`（输入位于verify_arch之前）。

## FIX-270 任务状态

| ID | 结果 |
|---|---|
| FIX-270-01 | 源码修复、延迟分配负向/正向测试通过；真实Apple复验待执行 |
| FIX-270-02 | H264/H265 样本字节/解码等价通过；实际本机显示待验收 |
| FIX-270-03 | 同一显示路径修正；外部模式预览待验收 |
| FIX-270-04 | 真实 macOS CoreMedia 门禁已实施，Apple执行待验收 |
| FIX-270-05 | lipo输入顺序修正、拒绝错架构测试通过，Intel真实下载及运行待验收 |
| FIX-270-06 | Linux与Darwin夹具隔离已实施，Darwin编译待验收 |
| FIX-270-07 | 真实暂存事务及能力准入本地回归通过 |
| FIX-270-08 | Build011本地完整复测退出0，macOS Full待验收 |
| FIX-270-09 | CarLife新旧版真实H264 36幅像素等价本地通过，macOS Full待验收 |
| FIX-270-10 | 可移植F04 16/16独立门禁通过；3项Apple门禁及完整19/19待执行 |
| FIX-270-11 | 生产错误门控夹具100个依赖帧拒绝、20次重复关键帧失败无重复请求、下一关键帧成功；实际设备待验收 |
| FIX-270-12 | 现行架构、直通、媒体时间、Build018及269测量工具本地保护性测试通过；真机待验收 |
| FIX-270-13 | 累计台账、测试日志、Git Bundle及独立离线恢复随本包交付 |

## 实际测试及限制

- Linux Swift编译运行：真实H264/H265各30帧直接写入字节等价、FFmpeg解码像素一致；旧flags=0负控制模拟-12707。Apple分支没有执行。CarLife新旧版本各12初始+6恢复画面，共36幅等价；FFmpeg原生Linux工具真实libx264 encode/ffprobe/decode；lipo命令顺序与拒绝架构为离线夹具，未运行macOS lipo。Build011完整本地复测退出0（四组浏览器码流共144输出帧像素比较、60本机样本、时序及恢复检查）。
- F04 portable 16/16，每个 `results.tsv` 子门禁退出0；Apple codec smoke、Apple media setup、Apple PXC session 3项待执行。运行时工作区包含本轮实际改动，F04环境文件记录父提交及tracked_sources=modified，不冒充干净提交上的CI证据。Build011第一次外层工具超时未保存退出码，子进程输出保留，后续独立完整复测取得明确退出0。现行架构门禁通过；历史 `verify_architecture_ownership.py` 仍因退役 `Architecture/ownership.json` 不存在而失败（Build267已有同类记录），保留失败，不复活该历史清单。
- 当前环境Linux，无 Xcode、Apple SDK、iPhone/真实车机、实际Windows；未构建或提供Build270 IPA，未完成Mac Full、Apple门禁、真机H264/H265显示及外部预览验证，不虚报CPU/功耗/延迟。
- 保留原38项任务。VIDEO-02仍黄（第5项真机缺陷已源码修正、待Apple设备验收）；CI-03、PERF-02仍待真机/CI。已获6项无已知阻断的源码阶段成果，第5项为待复验修复，第8项待配对测量，不能宣称8项全部完成。
- Build269性能模板固定Build261/268，因Build268含已知CoreMedia缺陷，暂停使用它作为正常优化后样本；保留历史模板与工具，不改变其固定身份。先验证Build270实际显示、全回归及新对照提交，再在独立证据清单中测量，不把之前失败的样本用于性能收益比较。

## 真机与CI验收顺序

1. Windows菜单4、5校验/恢复；由用户授权执行Intel Full，检查新IPA Build270与Git身份、FFmpeg签名及实际架构、Build011真实CoreMedia标记及全门禁、F04 19/19。再执行Apple Silicon Full及原Quick/Windows验收。
2. 安装准确Build270，分别测试本机H264/H265首帧与持续显示、外部浏览器/CarLife/通用亿连本机预览、格式切换、前后台、重复启停、关键帧恢复。检查实际屏幕非黑屏及日志不再出现-12707；仅TCP写入完成不能替代显示验收。
3. 保留测试证据后再恢复性能测量，继续原生协议优先、兼容直通、仅必要转换。未取得证据前暂停新增功能/性能优化。
