# Build295 本次复测摘要（Linux）

本次从 Build294 正式 Git Bundle 克隆，最新累计补丁 git apply --check 及应用成功（48文件、+1981/-170），未重复叠加。仅增加版本与交接资料，生产业务与累计补丁一致。App 和两处 Widget CURRENT_PROJECT_VERSION 均为295，营销版本0.9.9。

以下脚本在本次恢复的累计源码、Build295版本设置下实际运行，最终退出码均为0：

| 脚本 | 范围 | 退出码 |
|---|---|---:|
| test_browser_initial_preflight.py | 一次提交、超时、退休代际、复用监听器（源码/夹具） | 0 |
| test_easyconn_audio.py | 真实提取FIFO actor阻塞夹具、一次关闭、旧写入、专用保护 | 0 |
| test_scoped_audio_setup.py | 独立SETUP生命周期、回调及STOP、退休清理 | 0 |
| test_carlife_video_queue_retirement.py | 旧工作器、末帧退休、并发唤醒 | 0 |
| test_media_setup_preflight.py | 19个plist、6个配置对照、7个分片配置解析；非加密媒体 | 0 |
| test_system_audio_fallback.py | plist/协议报告及Build018回退保护 | 0 |
| test_native_input_sync.py | CLIENT_INFO及输入同步、9种输出mask | 0 |
| test_derplay_build_version.py | 实际版本策略及合成IPA元数据/校验；不是正式IPA | 0 |
| test_carlife_audio_progress.py | 完整便携音频队列定向门禁，含新增作用域、视频工作器及FIFO测试 | 0 |

累计补丁所有变更Swift文件逐个 `swiftc -frontend -parse` 退出0；`git diff --check` 通过。未执行 Apple SDK 类型检查、正式 Apple Full、完整 SwiftPM/Core、加密跨编码 XCTest、CoreMedia 实际尺寸、亿连真实 Core 阻塞集成、H264完整像素对照、真实车机及实际性能。历史测试以 `Build294-Pending-Capability-Stage1-3.md` 逐轮记录为准，不计入本次九项复测。测试中生成的合成IPA只在临时目录使用，不交付。无原始日志附件，无正式IPA，无远程推送。正式版本验收仍开放。
