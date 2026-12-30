# Build256 — 单 Mac Runner 编译架构与排队诊断

基线 Build255 `b682d65`（55 提交）。用户确认 CI-QUEUE-01～24；原38项正式任务及全部历史专项台账保留。本轮不修改应用业务：App 内仅 CFBundleVersion 255→256，生成的 Widget 工程构建号同步；其余 App、Modules、Sources、ProjectionWidget、协议、音视频、输入、BMS、CarLink 业务源码不变。未推送远程，不取消用户已有任务。Build255 真机验收仍待用户反馈。

| 编号 | 实施及验收状态 |
|---|---|
| CI-QUEUE-01 | 从首个实际执行步骤计算执行时长，不将 queued Job 的 started_at 当作编译开始；排队估算注明时间来源。 |
| CI-QUEUE-02 | 查询真实 Run/Attempt/Job、Runner 名称、标签、步骤状态及 Check Run 信息；保留旧 Run ID 兼容。 |
| CI-QUEUE-03 | 查询 GitHub 官方公共 Statuspage summary JSON；不向该端点发送仓库或账号数据；失败不阻断日志下载。 |
| CI-QUEUE-04 | 依据明确平台信息分类容量、并发、额度、分配失败及超时；无明确证据显示未知。全球服务状态不等同于单任务原因。 |
| CI-QUEUE-05 | 原有最多30个 Mac Job（完整+Rust）/26个（快速+Rust）改为 1 个 Mac Job；总共3个 Job（Ubuntu预检、Mac、Ubuntu汇总）。等待调度及真实耗时需实际CI验证。 |
| CI-QUEUE-06 | 4项原纯Python/结构预检（架构、BMS显示隔离、CarLink资源、Bonjour隐私）迁至Ubuntu，新增CI门禁清单及队列诊断测试；Swift/C/Apple工具链依赖检查保留Mac。 |
| CI-QUEUE-07 | CarLink Rust、正式Xcode、FFmpeg、22独立门禁、完整F04同一Mac，IPA在回归前独立上传。 |
| CI-QUEUE-08 | 观察到等待≥10分钟给出中文提示；不自动取消、重试、切换Runner或推测容量。 |
| CI-QUEUE-09 | 显式 `--self-hosted` 选项；官方 Intel/ARM runner仍默认。自托管仅私有仓库main，标签 self-hosted/macOS/X64或ARM64/derplay；验证真实架构，独立专用工作区，禁用GitHub跨运行缓存恢复；实际自托管未验。 |
| CI-QUEUE-10 | 菜单3生成 timing-report.json，记录每Job/Step时长、等待依据、全球状态、证据消息和Run墙钟估算；历史并行Job总秒数非墙钟时间，未知字段为null。 |
| CI-QUEUE-11 | 每Mac Job仅checkout一次，环境/依赖本地复用，分阶段状态日志。 |
| CI-QUEUE-12 | Cargo --locked保留，host check/test/iOS target共用CARGO_TARGET_DIR；依赖及精确源码/SDK/工具链Rust target缓存，始终调用Cargo验证/构建，静态库arm64与SHA检查，真实命中待Mac。 |
| CI-QUEUE-13 | CAS仅缓存内容寻址数据、不缓存App；架构/系统/Xcode/Swift/SDK/链接模式/commit键，记录缓存恢复精确命中及工具链标识；真实编译器缓存收益待CI。 |
| CI-QUEUE-14 | 每次Mac执行一次既有FFmpeg准备策略；保留Intel签名静态包及ARM原策略、两项真实媒体门禁。 |
| CI-QUEUE-15 | 去掉跨Job Rust库上传/下载/重复复制；改为同一工作区原位验证及链接；保留IPA、诊断检查点及最终日志。 |
| CI-QUEUE-16 | Build255的22个独立门禁名称与真实命令逐项一致，无continue-on-error绕过；IPA上传后各门禁独立执行。 |
| CI-QUEUE-17 | 原19项F04 shell脚本字节级不变，完整模式同一Mac运行原4个分片，分别存储证据；每个门禁必须恰好执行一次且终态成功。 |
| CI-QUEUE-18 | 原H.264/H.265媒体检查、CarLife真实帧、Rust --locked、Apple SDK/Xcode命令保留；真实Mac运行待用户CI。 |
| CI-QUEUE-19 | ci_run.py watchdog及独立日志原样保留；各阶段timeout，Mac Job总330分钟；媒体/独立门禁/F04检查点，失败继续收集其余独立门禁（有真实IPA且未取消时），最终失败不标记成功。硬Job超时仍可能截断未执行门禁。 |
| CI-QUEUE-20 | 修复历史test_ci_efficiency.py针对已退役Job/matrix结构的断言：保留增量选择测试，改为检查当前实际22+19门禁、运行条件、上传顺序、超时、单Mac图及证据校验。旧独立脚本本身未删除。 |
| CI-QUEUE-21 | 菜单3显示真实调度/步骤/等待状态并归档时间报告；新增只查询与30秒轮询命令，不取消远端。 |
| CI-QUEUE-22 | 七菜单编号、Y/Y/N既有流程、实际Run ID匹配、历史下载及离线恢复保留。 |
| CI-QUEUE-23 | 保留真实Release iPhoneOS构建、arm64 Mach-O、内嵌Git提交与SHA256验收，独立上传正式IPA；失败仅保留诊断产物，非正式验收通过。 |
| CI-QUEUE-24 | 本地验证工作流结构、实际可移植门禁、模拟CLI/缓存选择、证据拒绝测试；四种官方Runner/quick/full组合的真实Mac编译及Windows CMD待用户。 |

## 实施口径
- 快速：Ubuntu预检 → Mac环境及既有预检 → 可选Rust → 正式IPA → 两项真实媒体验证 → 22独立门禁 → 最终验收。
- 完整：在快速模式上增加启用Rust时的原主机check/picture测试和19项F04。保持原单项超时，不跳过测试。为避免同一Mac的Swift/Xcode争用和工作区副作用，本版Mac步骤顺序执行；原多Runner并行优势可能减少，不承诺未经测量的速度收益。Job硬超时330分钟，在官方托管6小时限制内，失败/缺少门禁证据不得通过。
- `Tools/ci256_gate_manifest.json` 为本轮门禁清单，`verify_ci256_results.py` 验证每项 ci_run 终态和F04分片成员；源头对比证据记录于交付 Evidence/Build256-tests。
- GitHub公开依据：https://docs.github.com/en/actions/reference/limits 、https://docs.github.com/en/rest/actions/workflow-jobs 、https://www.githubstatus.com/api 、https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/use-in-a-workflow 。GitHub内部排队起点和容量原因并非总可获得，故不伪造精准数字。Mac总执行时间含依赖、编译、门禁、上传，Xcode步骤时间另列。

## 一键工具
解压至全新目录，`DerPlay-OneClick.cmd` → 4 → 5 → 6（Intel完整）或7（Apple Silicon完整），确认Y/Y/N保持原流程。菜单3输入Run ID可查看当前状态、下载已上传的IPA、阶段日志及时间报告。若仅希望查看而不下载：在CMD退出菜单后运行 `DerPlay-OneClick.cmd --status-only 123456789`；持续查询 `DerPlay-OneClick.cmd --watch-run 123456789`，Ctrl+C只停止本地查询。请使用实际Run ID替换示例数字。
自托管可选：使用可信、专用、已配置对应Xcode/SDK/Rust等工具的私有仓库Mac，在GitHub注册并添加 `derplay` 标签，保留系统默认 `self-hosted`、`macOS`、`X64` 或 `ARM64`。仅在用户明确选择时 `DerPlay-OneClick.cmd --self-hosted`，仍用原菜单选择架构与quick/full；不自动回退。不得把带个人文件/凭证的日常Mac作为不可信工作流Runner。

## 本地验证边界
交付 Evidence/Build256-tests 保留实际执行日志、初次失败与复测记录、门禁比较及源码保护结果。测试夹具不是生产IPA，不冒充真实云端编译、真实Windows CMD、自托管或真机验收。正式IPA及实际Runner耗时以用户CI产物为准。

## 交付规范
`DerPlay0.9.9bulid256.zip`、`.ipa`、`.zip.sha256`、`-Tasks.md`、`-Verification.log`，保持用户指定的 bulid 拼写；内部0.9.9 Build256、分支build256。下一次任何实际修改必须递增至257，不使用功能标签/Hotfix替代编号。历史交付及原38项正式任务、专项候选和未完成事项不删除、不擅自销项。

## 实际本地回归结果（交付时）
- 38项定向脚本：初次36项通过，两个CI超时夹具在并行负载下失败；独立复测均通过（最终38/38，保留首次失败与复测日志）。其中原22项独立协议门禁全部通过。
- 两项真实FFmpeg媒体测试通过：H.264/H.265解码像素哈希与DTS时序，CarLife新旧封包及恢复画面哈希。
- F04原19项全部保留。Linux可移植16项中初次15项通过；negotiated-info在未修改Build255上同样失败（退出132），因Build255新增physicalMM诊断字段而旧精确断言未同步。仅更新Tools/DerPlayDockSmoke.swift的测试输入和完整预期字符串，保留几何/隐私等断言，复测通过。最终可移植16/16；其余3项Apple门禁、实际Rust/Xcode构建、四种官方Mac架构/模式及自托管Mac未执行，等待真实CI。
- 工作流3个Job、其中1个Mac，61个run脚本经bash -n检查；22项独立原命令一致，原19项F04脚本字节一致。未执行GitHub服务器端表达式验证或实际调度。历史test_ci_efficiency结构断言已改为新架构的严格门禁验证并通过。
- 证据中保留初次与复测的区别；结果为本地Linux验证，不代表完整Mac验收或实际编译提速。
