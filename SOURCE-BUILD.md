# DerPlay 源码构建

当前开发检查点为 0.0.1 Build145。ABI Epoch 1，Apple Full 和设备验收待运行。详见 [工程指南](docs/development/ENGINEERING.md)；本文件是当前构建说明，不是任何其他产品的发布入口。

## Windows 一键部署

解压交付包，运行 `DerPlay-OneClick.cmd`。需要 Git、GitHub CLI、Windows PowerShell 5.1+ 和有权访问 `personroad/DerPlay` 的 GitHub 登录。菜单 1/2 为 Intel/Apple Silicon quick，6/7 为 full，3 获取精确提交的 IPA 和日志，4 校验，5 离线恢复当前源码。禁止强推、自动合并和发布；远端分支非祖先时停止。无需手工编辑源码。

## macOS 开发

Xcode 26 系列（实际版本记录在 CI），Python 3、Swift、Git；CarLink 原生组件如需独立构建，按 [CarLink 说明](docs/carlink-direct.md) 安装 Rust/iOS target 和生成库。运行以下命令，输出目录必须新建或为空：

```sh
python3 Tools/verify_upstream_snapshots.py
python3 Tools/carwithin_source_unit.py --verify-lock
bash Tools/build_native_link_candidate.sh bundled build/local-bundled
```

这是候选原生构建入口。不要用旧单体构建替代 bundled/prebuilt/absent/standalone 验收；`Tools/build_native_link_candidate.sh` 支持 bundled、absent、prebuilt、provider-only、external-prebuilt，standalone 由完整 CI 另行执行。`Tools/generate_project.py` 是工程生成权威入口；保留 `TDSCarKit` scheme/工程名。不要编辑生成结果代替生成器。Release 优化不降级。

## Linux / macOS 可移植回归

```sh
bash Tools/test_quick_regressions.sh build/quick-tests
python3 Tools/test_candidate_acceptance_routing.py
python3 Tools/verify_architecture_ownership.py
python3 Tools/test_native_link_graph.py
```

以 [测试与验收](docs/development/VALIDATION.md) 的门禁为准。

## 身份及安装

源码不包含 Apple 签名材料。实机 CarPlay 需有权使用的有效 MFi 配件身份（[Apple MFi Program](https://mfi.apple.com/)），通过既有本地身份导入/构建机制配置；不得将证书私钥、签名文件、令牌或设备敏感数据提交仓库。IPA 为未签名产物，安装时需授权签名并保持正确 Bundle ID。App/Widget 版本一致，由工程生成与身份/IPA 门禁验证。Android 目录保留已有源代码，不是当前 DerPlay 活动开发或发布目标。
