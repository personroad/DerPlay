# Build295 连接管理验收阶段记录（未发布）

## 基线与范围

- 正式 HEAD: `ebb7a6e6dff29f984ca8b3a21167e3c451293cc5`；原始工作区干净。上一轮 69 文件累计补丁反向校验成功。
- 本轮只修复明确发现的历史导入回调门禁缺口，未进一步重构配置架构，未更改协议实现或媒体路径，未升版、提交、推送或生成真实 IPA。
- Linux x86_64 / Swift 6.2.1；没有 Apple SDK、设备或授权远程运行。以下是本地检查，不是 Full CI 或真机证据。

## CM-25 历史事务审计与修复（源码阶段）

| 路径 | 结论 |
|---|---|
| 车机二维码扫描/粘贴 | 读取/确认回调通过 `offersInstrumentQRImport` 复核原模式与现有 `connectionSettingsEditable`，拒绝待生效、刷新恢复、联网操作等冲突；保留原 Wi-Fi 表单填充及原地址更新，不复制密码进草稿。 |
| 车型预设文件、链接、相机导入及删除 | 保留原包解码、大小限制、安装、更新及确认；入口、异步下载完成、确认回调及自动更新重新检查连接事务可编辑状态。被锁定时不更新普通开关。 |
| 车型自动更新 | 前台、原开关、取消和时间限制保留。若下载期间开始刷新或建立会话，不执行后续安装或重建输出选择。已完成的较早安装可能需在后续正常重新加载预设时反映到菜单，尚待界面验收。 |
| 汽车亿连发送记录恢复 | 原有停止状态及输出类型门禁、有效记录验证、用户确认/精确绑定网络授权保留。发送记录不是实际出画证明，不强行替换成普通快照。 |
| 凭证、真实设备配对、校准和 BMS | 保持之前的独立操作边界。本轮未改动其实现。完整历史行为等价性仍待设备验证。 |

新增静态断言接入原 `test_connection_profiles.py`，检查上述入口和实际确认/异步完成回调的门禁顺序；并非模拟全部 UIKit 交互。

## CM-26 本地验收证据

最终修改后单独执行并收集退出码：

| 脚本 | 退出码 |
|---|---:|
| test_connection_profiles.py（含字段审计、恢复协调器） | 0 |
| test_connection_settings_layout.py | 0 |
| test_derplay_automotive_media.py | 0 |
| test_derplay_automotive_tcp.py | 0 |
| test_carlink_picture_bridge.py | 0 |
| test_bms_mode_display_policy.py | 0 |
| test_ninebot_bms_boundary.py | 1（缺 Upstream/manifest.json，环境阻塞） |

另通过控制器 Swift 语法解析、字段分类脚本、git diff --check。汽车亿连媒体夹具经 FFmpeg 解码 15 帧像素哈希一致；CarLink 为 Swift/C ABI 模拟，不是实际 Rust 设备构建。连接配置测试含 76 原始模式、684 往返/隐私断言、1000 草稿循环及 20 次持久化更新、生产回退协调器夹具。无实际 iOS 资源/内存数据。

扩展回归共启动 63 个 Python 脚本；汇总器误将 Future 对象序列化，未保留该批可靠退出码，故不宣称整批通过率。逐项日志确认下列失败，其中前三个在干净正式基线上分别复测退出 1，同样复现：

- `test_carlife_video_negotiation.py:70`：旧字符串断言未覆盖 `browserPreparedConfiguration ?? self.carLifePreparedConfiguration ?? config`。
- `test_browser_native_pcm_path.py`：提取夹具缺 `notePCMOutput`。
- `test_browser_run_retirement.py`：提取夹具缺 `ReceiverScopedAudioMediaSession`、`releaseRetiredAudio` 等。
- `test_ci_runner_resilience.py`：并行扩展回归中短超时测试未收到预期输出；随后单独复测退出 0，未降低门禁。
- `test_ninebot_bms_boundary.py`：缺真实上游清单，不能伪造补齐。

以上三项既有门禁缺陷应独立修复测试并保留原业务断言，再启动双架构 Full。不能直接认定生产媒体故障，也不能删掉门禁。扩展回归中视频媒体夹具、通用亿连 H264 像素比对、九号图像桥等产生通过输出，但未作为独立退出码结果计数。

## CM-27 后续 CI 与真机验收（未执行）

现有 `.github/workflows/ios-build.yml`：`workflow_dispatch` 的 `profile=full`；Apple Silicon `runner=macos-26`，Intel `runner=macos-26-intel`。已有 Windows 工具菜单 7 和 6 分别对应两者；须先将同一验收源码固化为明确 Git SHA 并经用户授权部署（当前不提交、不推送）。两次 Run 必须核对同一 SHA、实际架构、各门禁、正式编译、IPA 与日志；不使用历史 Run 或合成 IPA 夹具冒充。

| 真机验收项 | 通过条件 |
|---|---|
| 当前/新建/已保存连接及历史导入 | 所有入口、保存/取消/草稿恢复、模式独立参数及旧记录兼容；受保护操作按原要求执行 |
| 运行中编辑 | 本机/浏览器/CarLife/通用亿连分别验证持续音视频及输入；无非预期 stop/start、音频中断或画面重置 |
| 刷新失败 | 无效目标在停止前被拒；停止后应用/启动失败只回退一次；旧会话实际音视频恢复，原连接也失败时终止；主动停止不会延迟重启 |
| CarLink、专用两轮车、BMS | 原配对、固定协议、媒体及按键、BMS 原有业务无回归；完整九号上游证据及原门禁须可用 |
| 长期运行 | 记录实际 CPU、内存/峰值及增长趋势、发热、断连恢复及 AV 连续性；与相同设备、相同模式及设置的正式 Build295 比较，不用本地模型循环替代真机数据 |

源码阶段主要架构保持冻结；下一阶段仅根据真实证据修复缺陷，不再扩大统一编辑器范围。
