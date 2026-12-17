# DerPlay

DerPlay 是面向 iPhone 的车载互联与投屏应用，提供独立的产品界面、统一的运行时协调、车辆输出和电池数据展示。以成熟的投屏引擎为基础，保持独立产品体验及低冲突的同步能力。

[English](README.en.md) · [产品需求](docs/development/PRODUCT.md) · [架构设计](docs/development/ARCHITECTURE.md) · [开发任务](docs/development/TASKS.md) · [开发指南](docs/development/ENGINEERING.md) · [AI 交接](AGENTS.md)

## 当前版本

- 开发基线：0.0.1 Build142；非正式发布，尚未完成该版本 Apple CI 与实车验收。
- iPhone/iPad：iOS/iPadOS 16.0 起；实时活动扩展最低 iOS 16.2。实际系统及设备兼容性需验证。
- Bundle ID：`com.personroad.derplay`。
- 当前阶段：底层 ABI、并发安全、协议可靠性及工程效率整改，暂停新增产品功能。

## 产品能力

- 本机 CarPlay 预览、全屏、OEM、布局与触控交互；独立首页、设置和车辆配置。
- 兼容浏览器及多种汽车、两轮车仪表的投屏路径；车型与协议支持以实际接入和测试为准。
- BLE/BMS 电池数据读取、真实车辆数据卡片及原有展示能力。
- 音视频、输入、会话恢复及诊断日志；现有能力保留，实验档不视为已通过实车认证。

车辆配置、连接条件及实验状态见 [车型兼容资料](docs/development/VEHICLES.md)；现有资料中的历史验证状态不是当前版本实车结论。

## 安装与开发

本项目没有随源码交付签名 IPA。Windows 用户使用交付包根目录 `DerPlay-OneClick.cmd`，选择 Intel 或 Apple Silicon 快速构建/完整验收，完成后获取当前提交的未签名 IPA 与日志。安装需合法签名；实际 CarPlay 联调需授权的配件身份。仅在停车状态操作测试，局域网接收仅在可信网络使用。

macOS 开发者使用 Xcode、Swift、Python 3；工程生成、原生模块编译、验收与打包说明见 [源码构建](SOURCE-BUILD.md)。Linux 可运行独立 Swift/C/Python 回归，不能替代 iOS 真机编译。不要将开发签名、配件私钥、令牌等写入 Git 或交付包。

## 架构与维护

DerPlay Application → 轻量 DerPlayCore / AppHost → 精简 IntegrationContracts SDK → 独立投屏引擎及粗粒度能力模块；NativeBoundary 负责必要的共享原生边界。成熟协议不重复实现，核心运行时不引入第二套全局控制器。模块路径与真实构建关系见 [架构设计](docs/development/ARCHITECTURE.md)。

任务和验收状态唯一入口：[TASKS.md](docs/development/TASKS.md)。设计、实施及证据分别记录；历史说明不是活动任务，不保留旧版产品安装包或回滚交付物。详见 [测试与验收](docs/development/VALIDATION.md) 和 [上游及工程管理](docs/development/ENGINEERING.md)。

## 许可

以仓库 [LICENSE](LICENSE)、[THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt)、[LICENSES](LICENSES/) 及各组件许可为准；已有署名与许可义务不因项目归属或文档精简而改变。

参考项目：CarWithin、TDSCarKit。
