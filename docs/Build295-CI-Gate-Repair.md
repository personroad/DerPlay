# Build295 CI 门禁修复与验收第二轮（未发布）

## CM-28：三个历史 CI 缺陷修复

正式 HEAD `ebb7a6e6dff29f984ca8b3a21167e3c451293cc5`，基于上一轮 70 文件验收累计补丁。Linux x86_64、Swift 6.2.1、Python 3.13.5、FFmpeg 7.1.5。连接管理主体及生产业务冻结；独立恢复上一轮累计补丁后按文件内容比较，源码/资源/工作流无变化，本轮仅修复以下三个测试脚本并更新文档：

- `test_carlife_video_negotiation.py`：保留原方法运行验证及监听、提交顺序断言；更新共享浏览器/CarLife 配置选择优先级和原始配置回退断言，增加自动画布或帧率才启用预协商的完整条件检查。
- `test_browser_native_pcm_path.py`：补充 recording `notePCMOutput`，断言 stage、缓冲内容、输出次数，并保留原解码、路由、PCM 全值域、边界和隐私断言。
- `test_browser_run_retirement.py`：提取真实 scoped 协议定义、保留 genericSiri 计算、补齐隔离 CarLife/PXC 端点的签名；意外进入车辆路径立即失败，浏览器/本机模拟端点实际 conform scoped 协议并验证四个车辆专用回调未安装。保留旧会话、订阅、PCM/视频队列、私有音频及输入原有断言。

三项先独立复测均退出 0，再纳入下列扩展回归；没有移除原有门禁，没有改动生产代码。

## CM-29：本地回归（终态证据）

67 个脚本全部获得终态退出码：66 通过，1 因缺上游原始证据退出 1（阻塞）。包含工作流 22 项 independent、16 项可移植 F04、6 项平台无关源码检查、7 项 mac preflight 的可移植脚本、两项媒体脚本及额外回归，存在交叉覆盖不重复计数。CI Runner 韧性测试单独运行，未改超时断言。此表是本地直接执行脚本的结果，不是 GitHub Actions 的 gate status 或 Full CI Run。

| 脚本 | 退出码 | 耗时（秒） |
|---|---:|---:|
| `audit_connection_field_coverage.py` | 0 | 3.35 |
| `test_audio_capability_admission.py` | 0 | 3.81 |
| `test_audio_policy_privacy.py` | 0 | 4.03 |
| `test_audio_session_dispatch.py` | 0 | 2.43 |
| `test_bms_mode_display_policy.py` | 0 | 2.73 |
| `test_bonjour_privacy_configuration.py` | 0 | 2.86 |
| `test_browser_audio_negotiation.py` | 0 | 12.98 |
| `test_browser_audio_receive.py` | 0 | 2.44 |
| `test_browser_audio_restart_budget.py` | 0 | 3.57 |
| `test_browser_media_compatibility.py` | 0 | 5.46 |
| `test_browser_native_pcm_path.py` | 0 | 3.95 |
| `test_browser_pcm_precision.py` | 0 | 1.97 |
| `test_browser_run_retirement.py` | 0 | 24.79 |
| `test_build001_architecture.py` | 0 | 7.60 |
| `test_build021_swift_semantics.py` | 0 | 38.97 |
| `test_carlife_audio_capabilities.py` | 0 | 3.36 |
| `test_carlife_audio_negotiation.py` | 0 | 9.91 |
| `test_carlife_audio_progress.py` | 0 | 17.13 |
| `test_carlife_discovery_diagnostics.py` | 0 | 1.66 |
| `test_carlife_geometry.py` | 0 | 5.57 |
| `test_carlife_video_negotiation.py` | 0 | 3.46 |
| `test_carlink_picture_bridge.py` | 0 | 6.45 |
| `test_carlink_resources.py` | 0 | 1.65 |
| `test_ci_efficiency.py` | 0 | 2.75 |
| `test_ci_queue256.py` | 0 | 3.16 |
| `test_ci_runner_resilience.py` | 0 | 21.60 |
| `test_ci_tools.py` | 0 | 70.01 |
| `test_connection_profiles.py` | 0 | 31.37 |
| `test_connection_settings_layout.py` | 0 | 7.45 |
| `test_deployment.py` | 0 | 10.49 |
| `test_deployment_architecture.py` | 0 | 5.12 |
| `test_derplay_automotive_media.py` | 0 | 16.42 |
| `test_derplay_automotive_tcp.py` | 0 | 48.05 |
| `test_derplay_build_version.py` | 0 | 17.00 |
| `test_derplay_dock.sh` | 0 | 17.45 |
| `test_derplay_easyconn_generic.py` | 0 | 15.89 |
| `test_derplay_interconnect_brands.py` | 0 | 1.28 |
| `test_derplay_open_cfmoto_route.py` | 0 | 2.02 |
| `test_device_performance269.py` | 0 | 1.54 |
| `test_easyconn_single_video_queue.py` | 0 | 12.24 |
| `test_easyconn_video_pull.py` | 0 | 11.84 |
| `test_generic_easyconn_canvas_preflight.py` | 0 | 3.12 |
| `test_generic_easyconn_h264_relay.py` | 0 | 21.23 |
| `test_handlebar_volume_context.py` | 0 | 4.65 |
| `test_home_glass_dock.py` | 0 | 24.40 |
| `test_media_setup_preflight.py` | 0 | 10.32 |
| `test_native_corner_mask.py` | 0 | 12.48 |
| `test_native_input_policy.py` | 0 | 6.32 |
| `test_native_input_sync.py` | 0 | 8.27 |
| `test_ninebot_bms_boundary.py` | 1 | 1.54 |
| `test_ninebot_picture_bridge.py` | 0 | 5.90 |
| `test_output_picture_telemetry.py` | 0 | 12.95 |
| `test_peer_report.py` | 0 | 8.50 |
| `test_pending288_theme_wifi.py` | 0 | 7.57 |
| `test_pip_audio_lease.py` | 0 | 1.58 |
| `test_projection_session_ownership.py` | 0 | 2.54 |
| `test_recovery10_video_menu.py` | 0 | 5.69 |
| `test_recovery20_carlife_video.py` | 0 | 20.61 |
| `test_recovery26_carlife_feature_order.py` | 0 | 8.79 |
| `test_scoped_audio_setup.py` | 0 | 9.29 |
| `test_settings_refresh260.py` | 0 | 6.66 |
| `test_startup_progress_wiring.py` | 0 | 1.77 |
| `test_system_audio_fallback.py` | 0 | 7.35 |
| `test_transparent_video_relay.py` | 0 | 2.92 |
| `test_video_media_pipeline.py` | 0 | 65.46 |
| `test_voice_call_microphone.py` | 0 | 6.11 |
| `verify_projection_audio_policy.py` | 0 | 3.51 |

额外独立执行（不计入 67 脚本）：

- `swift test --package-path App/Protocols/EasyConn/Core --scratch-path <独立构建目录> --jobs 2 --filter LinkEndToEndTests`：Linux 实际编译并执行 41 个 XCTest，用例零失败，退出 0；不等于 macOS Runner 或实际车机测试。
- `python3 Tools/prepare_ci_ffmpeg.py`：退出 0，真实 libx264 编码、ffprobe 和 3 帧解码哈希检查通过；Linux 已有 FFmpeg，不是 macOS 安装/签名验收。
- 独立恢复工作区 `generate_project.py` 与 `verify_derplay_identity.py`：均退出 0，42 个独立 shell 源文件归属 App 而非 Widget，生成 pbxproj 与累计源码字节一致。未执行 Xcode 编译。
- git diff --check、累计补丁正反向检查通过；正式 HEAD 保持不变。

## CM-30：九号/BMS 原始上游证据

现有 `test_ninebot_bms_boundary.py` 第一阶段读取 `Upstream/manifest.json` 时即退出 1。Git 历史无该文件，恢复包、归档索引指向的历史目录与工作区均缺少以下实物。原交付 ArchiveIndex/FILE-LOCATIONS.tsv 与 FULL-Build014-SHA256SUMS.txt 提供期望 SHA256；不是对缺失文件的实际哈希验收。恢复原件后按下列路径置入 Upstream/，校验原始哈希再跑原门禁。

| 目标相对路径 | 期望 SHA256 |
|---|---|
| `Upstream/manifest.json` | `ce705cd3529457d401a1051b2e53dabb6df16cf6cf21efd6c752c2625750758f` |
| `Upstream/snapshots/CarWithin-2b17cab.zip` | `2434b9f75b984ea9eafe36660b5607a30c8e0aa8aac5cc0fae1e1ec0c99067d0` |
| `Upstream/snapshots/CarWithin-75d6b348.zip` | `97aa354b59f3b3db02a81f98fa18af1021315799b0edd67857257dddc146a472` |
| `Upstream/snapshots/CarWithin-base-ffc00a14.zip` | `0646546f7fd4b89e12128b5d961f36af1481c3910c4fa6143b8c69268a495be8` |

历史原件路径前缀 `History/Build001/Evidence/legacy-Upstream/`；三个 ZIP 标记 original full archive only。未伪造 manifest、快照、哈希、通过输出，也未改变原门禁。BMS 模式与九号图像桥接本地测试已通过，但不能代替来源比对。该历史来源门禁不在当前 Full manifest 的正式门禁清单内，仍作为额外独立审计保留。

## CM-31：双架构验收准备（未执行）

复核现有 workflow_dispatch `profile=full`，Apple Silicon `runner=macos-26`（菜单 7）、Intel `runner=macos-26-intel`（菜单 6）。不改现有 Runner/门禁。后续需经用户明确授权固化同一累计补丁到一个 Git SHA、部署到私有仓库，再使用相同 CarLink 配置、相同缓存策略分别运行。首轮定位问题可用默认 xcode_cache=false；CarLink Rust direct 专项必须明确启用 carlink_native=true。比较实际 Run ID、Attempt、head SHA、Runner 架构、完整终态门禁、未签名 IPA 及 SHA256。未修改正式 Windows deployment manifest 或发布历史；它仍指向正式 Build295 而非当前未提交源码。

Apple-only `test_audio.sh`、`test_kove450rr_source.sh`，Apple 架构下的 EasyConn XCTest、正式 Xcode/IPA、macOS 环境/签名工具及可选 Rust iOS build 均未执行。当前没有 Apple SDK/xcodebuild、cargo 或远程 CI 授权。真实设备验收、音视频连续性、刷新后实际恢复、功耗/内存/发热均未执行。保留正式 38 项任务统计；不升版、不提交固化、不打包发布、不推送。

下一步：恢复缺失来源证据与继续双架构验收准备；不要为通过历史测试而改正常的协议生产实现。
