# F04 Build145 第三次接管检查点

以 `7169f21` 为指定祖先，从完整交接包还原 `20831a8` 后接续。App 和 Widget 的构建编号进入 145。正式候选仍取决于生产构建和设备验收。

| 任务 | 本轮源码与验证范围 |
|---|---|
| A03、B04–B05、D01、E03、E05、I01 | Provider 先验证整个媒体 SETUP，再为流分配资源并序列化响应，最后替换已安装的流。监听器分配失败时现有媒体继续由原流负责，暂存对象释放。音频数据回调在 renderQueue 上等待路由决定安装后再接收数据，避免浏览器路线在准备期间误入本地出声分支。麦克风采集图延后至授权后创建。原生播放起始日志记录协商格式、Mixer 和当前 iOS 会话采样率和声道、输出端口类型。实际设备行为待验证。 |
| D04–D08、F05、I02 | 中英文浏览器 1.0.7 按各流最大时间戳计算积压，MSE seek 暂停伴音订阅并断开旧 Web Audio 节点，复用视频时钟恢复。连续 PCM 路径按当前采样率和声道做精确归一化，淡入只处理淡入区间。生产 JS 的 Node 回归穷举 12 种现有采样率和声道组合的 65,536 个 Int16 值，并覆盖乱序、停顿和跳转。实际 WebKit/MSE、输出重采样、端到端延迟与功耗待测。 |
| C04、F02–F06、I03 | 后台保活和 PiP 共享原子租约快照，关闭最后一个租约时在 renderQueue 复查。PiP 在音频准备成功后创建控制器，按身份过滤退休的通知。已增加 Swift 共享租约和实际宿主跨模块类型检查。 |
| E05、G02–G05、I03–I04 | Siri 临时音频域和关闭回写开关后的延迟回写回声，在原音频域按事件来源、时限和音量对识别。重复或无配对的中断边沿保留合法手势。第一个映射同步触发 Siri 时，取消旧第二手势。保留映射与特殊车型准入。 |
| I05 | Full CI 归档 F04 每项日志与提交、树和执行模式。ABI fixture 验证编译及公开接口参数的精确匹配，拒绝 simulator、Catalyst 或丢失对应 Xcode 验证路径的 iPhoneOS 接口证据。Linux 用 libplist 验证生成工程链接图和 standalone 源码归属，实际 Apple 二进制及 SDK/Provider 兼容门禁待运行。 |

Provider 仅改动 `CarPlayMediaSession.swift` 和 `CarPlayAudio.swift`，源码提交为 `aee92bf`、`4c6748f`，本地集成 revision 为 `derplay-f04-media-setup-checkpoint3`。上游快照继续固定。SourceMap 按实际声明重新绑定，并按多行签名校正 15 个 PiP 委托锚点。SDK ABI Epoch 1 及现有接收格式声明继续使用原契约。交付中的 Provider 差异用于审查，恢复 bundle 已包含同一变更。

缺少 Swift、Xcode、Apple SDK、实机及实车。聚合门禁仍要求所选检查全通过。检查点中的测试日志与结果按 Git commit/tree 绑定。原生直出、音质、系统会话、所有车型及原 [真机门禁](F04-DEVICE-ACCEPTANCE.md) 继续待验收。
