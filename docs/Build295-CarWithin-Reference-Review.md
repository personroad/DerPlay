# Build295 — CarWithin 新上游参考基线

## UPSTREAM-01：证据及历史状态

用户授权停止寻找四份历史归档，将新上传 CarWithin-main.zip 作为独立参考基线。它不是历史原件，不重写已有 Git 提交，不伪造原 manifest 或快照。`Tools/test_ninebot_bms_boundary.py` 保持原样；旧来源审计状态为“历史归档不可用，未验证”，不再作为后续开发前置条件。原历史期望哈希仍保留在 `docs/Build295-CI-Gate-Repair.md`（CM-30）。旧审计未纳入当前 Full CI，本轮不改变 CI 门禁。

新参考包：CarWithin-main.zip，ZIP 注释 ca5f872df2e7edfd800f545719d8870dbda0740d（仅本地档案声明，未与远端 Git 对象核实）；SHA256 3cab9466476a485abc47f64eb9350348509766565d27136bbb2c36322288ce18。本包实际 1,045 条目，925 普通文件，CRC 全通过。完整文件尺寸与 SHA256 在 `Upstream/CarWithin-ca5f872-reference.json`。原包独立保存，不复制进生产仓库；再次执行真实上游比较需要原 ZIP。

## UPSTREAM-02：差异及保留决定

对照 DerPlay 冻结候选 312d4c8a0f47613ab9f842023cd140fcfe02864b。56 个与九号、BMS、CarLink 命名相关的 App、核心及 Native 源码/配置文件，15 个字节一致、2 个按明确适配还原后相同、15 个存在差异、24 个未建立一对一映射。完整路径、哈希、差异状态见 `Upstream/CarWithin-ca5f872-boundary.json`。这不是全仓库逐方法语义审计；未映射不代表功能缺失，差异不代表缺陷。

- 九号 wire：原协议还原后仅两个 Data 非零 startIndex 修复、一处注释措辞、模块访问控制和本地化适配，保留 DerPlay 的切片修复。BMSAccessStore 还原模块访问后完全一致，不替换凭证存储。
- NinebotOutput：新版 DiscoveryProbe 可取消、释放占用的 UDP 端口，新增档位识别和 Wi-Fi-only 恢复时序调整。候选 UPSTREAM-04：先复现端口竞争、延迟响应和停止后再发现，单独评估。新版同时有已取消的 BMS 视频叠加，并缺少 DerPlay 已有画面输出统计；禁止整文件替换。
- NinebotH264Encoder：softwareOnly 参数值得在确有设备兼容需求时验证；上游不含本地同步 frameDropped 处理，且软件编码可能增加负载，不默认切换。NinebotKCPVideo 上游缺少已写入分段完成的画面统计，保留本地。配对页面保留本地无障碍设置；KeyStore 与上游的有效密钥长度判断形式不同，不迁移。
- BMS：多种只读解码、字段能力与统计文件相同；BMSExperience 新增后台已知外设恢复、GATT 等待上限、BMSLinkWatchdog 宽限。候选 UPSTREAM-05：在设备前后台恢复专项确认有效后再适配现有 BLE/reconnect 模块。不得覆盖 DerPlay 的 BLE 模块化、记录迁移、只读边界和已取消 BMS 投屏叠加。BMSDL 的模块导入和说明有差异；完整解码专项当前受 Apple CommonCrypto 阻塞。
- CarLink：本地与新版结构差异显著（本地 OpenXPlay 协议资源、统一 native crate、Swift 桥接，参考包分 Direct/Vehicle Rust 与若干辅助模块）。不能建立无依据的 Native 一对一映射。CarLinkDirect/Relay 的本地 PCM、AAC/语音、麦克风归属、画面统计、会话处理不可丢失；新版额外功能或修复需针对实际问题、独立审查协议及许可、真实 Rust/iOS/车机验收后才可合并。未执行任何生产移植。

## UPSTREAM-03：独立保护检查及实测

`Tools/test_carwithin_reference_boundary.py` 固定 118 个明确专用生产源码及资源的当前文件清单与 SHA256，验证新增、修改和缺失文件；不将共用 UI/全部依赖等同于已受完整哈希保护。需要有明确独立审查证据才能修改受保护清单和路径。无需上游 ZIP 可执行本地哈希保护；带 ZIP 才验证上游真实字节，二者输出明确区分。`--self-test` 在独立临时 Git 仓库验证四种拒绝场景。`Tools/test_carwithin_reference_wire.py` 使用原 ZIP 与本地实际 Swift wire 源码分别编译运行，唯一额外上游适配为无参数本地化函数；正常零起点 Data 的输出逐字节比较。非零起点切片由本地真实 NinebotWireTests 保护，不让已知存在切片风险的上游直接处理。

运行命令（从仓库根目录）：

```sh
python3 Tools/test_carwithin_reference_boundary.py --archive /path/CarWithin-main.zip --self-test
python3 Tools/test_carwithin_reference_boundary.py
python3 Tools/test_carwithin_reference_wire.py --archive /path/CarWithin-main.zip
swift test --package-path Modules/DerPlayNinebotProtocol --jobs 2
```

实际执行结果：

| 项目 | 退出码/结果 |
|---|---|
| 新参考边界（带原 ZIP）及四项反例 | 0，925 文件、118 本地保护文件 |
| 新参考边界（无 ZIP） | 0，仅本地/记录哈希验证 |
| 新 wire 差分 | 0，32 H264、6 JPEG、4 心跳计数、6 正常及4边界 AVCC 输入；156 行完全一致；输出 SHA256 3ad2996378b8788eb78aaa3bd219997b4ef5bf98fe582a280b7492c468aebfcb |
| NinebotWireTests | 0，7 XCTest，零失败（含切片修复） |
| test_ninebot_picture_bridge.py | 0 |
| test_carlink_picture_bridge.py | 0，Swift/C ABI mock 和 Rust 静态检查，不是 Rust 编译 |
| test_carlink_resources.py | 0 |
| test_bms_mode_display_policy.py | 0 |
| test_coarse_bms_provider.py | 0 |
| test_connection_profiles.py | 0 |
| test_audio_capability_admission.py | 0 |
| Tools/test_bms.sh | 1，编译阶段缺少 CommonCrypto/CommonCryptor.h；未执行 BMS 解码 XCTest |

九项既有回归中八项通过，一项平台阻塞；新增两项独立测试通过（边界同时跑带/不带 ZIP 两种模式）。不伪造 Apple SDK，也不移除原门禁。未执行 Apple 双架构 Full CI、Rust iOS 构建、真机及电池读取/配对/网络恢复验收。新独立检查暂不改动正式 CI 工作流，可在后续单独审查时接入门禁；无 ZIP 的 CI 不得宣称已复验上游档案。

本轮仅增加审计清单、测试和文档，不变更任何生产业务源码；正式 Build295 和冻结候选分支均保留。原 38 项任务不重新计数。任何后续上游移植必须独立评审、证明收益、保护现有音视频及专用业务并完成增量测试。禁止自动升级、覆盖、重新引入已取消功能或远程推送。

## UPSTREAM-04～09 独立研究检查点

详见 `docs/Build295-CarWithin-Upstream-Research.md`。仅 UPSTREAM-04 窄范围取消探测修复进入生产源码，原验收候选分支仍不变；其余五项按证据与设备限制保留独立研究或验收，不整体移植。边界清单仅更新独立审查确认的 NinebotOutput 哈希，保留旧值与依据。
