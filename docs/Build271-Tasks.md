# Build271 — FFmpeg帧同步兼容修复及CI功能命名

基线 Build270 `9f10f5b84721371787526147848b73f16a32eca4`。用户上传 Apple Silicon Full Run `52974905280` Attempt1 原始日志 ZIP SHA256 `f6bdebe782286e34fd0e64a4f47cfd7e3c91be176c78e531a1c651f08a766abc`。旧版 macOS 的60项状态中59项退出0；唯一 `build011-media` 退出1，FFmpeg 9.1 拒绝 `-vsync`。Build270 Xcode及IPA成功，22/22独立门禁及19/19 F04（含3项Apple）均通过，但该媒体门禁提前退出，真实CoreMedia测试未运行。不得将Build270结果冒充Build271。

## 实际修改

- `Tools/test_video_media_pipeline.py`（原 `test_build011_media.py`）、`Tools/test_coremedia_direct_buffer.py`（原 `test_coremedia_direct_buffer266.py`）统一 `-fps_mode passthrough`，不改变帧数、解码哈希、DTS或直接缓冲区比较。`prepare_ci_ffmpeg.py` 的实际3帧探测也使用新参数，提前验证工具能力；保留原签名、架构及编解码校验。
- 22项独立协议门禁、3项媒体门禁仍按原顺序及条件运行；12项独立编号及1项媒体编号改为功能名称，17个独立入口脚本改名（其内容逐字节相同），2个媒体相关入口改名，更新工作流、Quick脚本、manifest、归档路径及引用断言。F04原19项、四分片、全部命令及顺序逐字节不变，无新增Runner，无删除或合并门禁。
- 现行CI测试增加状态名称、归档、manifest一致性及旧媒体状态日志不能替代新门禁的负向检查。历史任务、旧日志和旧脚本来源保留在Git和下表；当前活动门禁使用新名称，其他历史专项工具与文档不作无关重命名。
- 不改生产媒体、UI、原生协商、Build270内存修正、CarLink、专用车型及Build018系统音频回退。仅App/Widget版本元数据更新。原38项任务保留。无远程推送。

## 22项独立门禁及媒体历史映射

| 历史门禁 | 当前门禁 | 历史脚本 | 当前脚本 |
|---|---|---|---|
| `version` | `version` | `test_derplay_build_version.py` | `test_derplay_build_version.py` |
| `peer-report` | `peer-report` | `test_build002_peer_report.py` | `test_peer_report.py` |
| `carlife-geometry` | `carlife-geometry` | `test_carlife_geometry.py` | `test_carlife_geometry.py` |
| `carlife-control` | `carlife-control` | `test_recovery26_carlife_feature_order.py` | `test_recovery26_carlife_feature_order.py` |
| `deployment` | `deployment` | `test_build002_deploy.py` | `test_deployment.py` |
| `ci-tools` | `ci-tools` | `test_build006_ci.py` | `test_ci_tools.py` |
| `build007-tools` | `deployment-architecture` | `test_build007_tools.py` | `test_deployment_architecture.py` |
| `build008-native` | `easyconn-video-pull` | `test_build008_native_paths.py` | `test_easyconn_video_pull.py` |
| `build009-native` | `browser-media-compatibility` | `test_build009_native_paths.py` | `test_browser_media_compatibility.py` |
| `build010-ci` | `ci-runner-resilience` | `test_build010_ci.py` | `test_ci_runner_resilience.py` |
| `build012-carlife` | `carlife-audio-capabilities` | `test_build012_carlife.py` | `test_carlife_audio_capabilities.py` |
| `build013-carlife` | `carlife-video-negotiation` | `test_build013_carlife.py` | `test_carlife_video_negotiation.py` |
| `build014-voice` | `voice-call-microphone` | `test_build014_voice.py` | `test_voice_call_microphone.py` |
| `build015-native-input` | `native-input-policy` | `test_build015_native_input.py` | `test_native_input_policy.py` |
| `build016-input-sync` | `native-input-sync` | `test_build016_input_sync.py` | `test_native_input_sync.py` |
| `generic-easyconn-canvas-preflight` | `generic-easyconn-canvas-preflight` | `test_generic_easyconn_canvas_preflight.py` | `test_generic_easyconn_canvas_preflight.py` |
| `carlife-discovery-diagnostics` | `carlife-discovery-diagnostics` | `test_carlife_discovery_diagnostics.py` | `test_carlife_discovery_diagnostics.py` |
| `build018-system-audio` | `system-audio-fallback` | `test_build018_system_audio.py` | `test_system_audio_fallback.py` |
| `build019-transparent` | `transparent-video-relay` | `test_build019_transparent.py` | `test_transparent_video_relay.py` |
| `build020-single-fifo` | `easyconn-single-video-queue` | `test_build020_single_fifo.py` | `test_easyconn_single_video_queue.py` |
| `carlife-audio-progress` | `carlife-audio-progress` | `test_build023_audio_progress.py` | `test_carlife_audio_progress.py` |
| `connection-settings-layout` | `connection-settings-layout` | `test_build024_connection_settings_layout.py` | `test_connection_settings_layout.py` |
| `build011-media` | `video-media-pipeline` | `test_build011_media.py` | `test_video_media_pipeline.py` |
| `media-tools` | `media-tools` | `prepare_ci_ffmpeg.py` | `prepare_ci_ffmpeg.py` |
| `carlife-video-relay` | `carlife-video-relay` | `test_recovery20_carlife_video.py` | 同左 |

## 任务状态

| ID | 状态及证据 |
|---|---|
| FIX-271-01 | 旧媒体参数修复，本地媒体测试通过 |
| FIX-271-02 | CoreMedia第二处旧参数修复，本地真实码流通过 |
| FIX-271-03 | macOS真实CoreMedia保留；Linux无法执行，待新Full |
| FIX-271-04 | 本地H264/H265最终样本60/60字节及解码等价；真实Apple样本待验证 |
| FIX-271-05 | video-media-pipeline完整本地退出0；Apple Full待验证 |
| CI-271-01 | 22项全部功能名称；12项历史编号实际改名 |
| CI-271-02 | manifest、Quick路径及相关门禁断言更新，F04定义不变 |
| CI-271-03 | 日志、状态及checkpoint路径同步，旧证据负向测试通过 |
| CI-271-04 | 19项F04完整保留，本地16项可移植测试通过，3项Apple待新Full |
| CI-271-05 | 22项独立脚本逐字节一致；本轮实际结果见下文 |
| CI-271-06 | 当前门禁历史编号清理，历史记录保留 |
| CI-271-07 | 累计台账与完整交接校验 |

## 测试边界及后续

Linux Swift 6.2.1、FFmpeg 7.1.5；完整本地媒体门禁退出0，H264/H265五种帧率300幅像素比较、直接写入60幅、浏览器144幅、CarLife36幅一致。实际macOS FFmpeg 9.1、真实Apple CoreMedia（必须打印 `REAL APPLE COREMEDIA:` 并继续通过所有检查）、Intel/ARM Full、新IPA及真机H264/H265/外部预览仍待用户执行。未用Linux替身冒充Apple。先进行Full，再以真机诊断确认-12707消失及实际显示，才确定性能对照。VIDEO-02、CI-03、PERF-02仍未销项。

## 本轮实际最终复测

- 22/22 独立门禁最终退出0；F04 16/16 可移植门禁逐项退出0；媒体链路、CarLife、FFmpeg准备及各CI结构/状态/归档检查通过。
- 31项本轮顶层检查最终退出0（其中包含22项独立、F04整组、媒体及辅助检查；不能与Apple Full的60份门禁直接相加或等同）。
- `ci-runner-resilience` 首次退出1：原2秒阻塞日志夹具未及时写入1MiB与LOCAL_MARKER，原超时退出124有效；保持测试、期限及断言不变，隔离复测退出0。未证明具体根因，保留首次日志，不宣称生产CI逻辑缺陷已修复。
- `coverage-proof.log` 核对独立脚本内容22/22、F04定义19/19与执行文件均与父提交相同、工作流差异仅门禁/路径命名；582个生产路径中仅App及Widget版本元数据有变化。
- 本轮全部本地结果不替代新macOS Full或真机证据；旧Build270的19/19是已取得的历史Apple回归证据，不能登记为Build271。
