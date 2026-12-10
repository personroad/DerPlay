# 历史：第一次未发布开发工作区（Build47 基线）

**后续已更新：请以 `unreleased-automotive-functional-completion.md` 和交付包 `AI-Handoff/16-ACTIVE-SCOPE.md` 为现行状态。以下记录仅保留第一次工作提交的证据。**

不是可安装的 Build48，不更改主版本或构建号。本记录仅说明实际改动与真实验证边界。

- EC13：汽车模式首次 H.264 关键帧 TCP 写入成功后记忆解析后的 IP、发现包名、显式连接协议、初始画布、帧率上限、触控及按键选择、发送尺寸/FPS。最多十二条，提供显式恢复与删除。IP 不是车机身份；不据记录自动识别或降级认证，不记录 Wi-Fi 密码，不代表车机已解码显示。存储及恢复逻辑测试通过，UIKit/真实车机待验证。
- EC04：汽车输出页加入车机 Wi-Fi 操作，扫码/预设填写后用户显式确认，复用原系统 NEHotspotConfiguration 加入链路。系统接受请求不等于连通，不自动启动 CarPlay。新增可选签名文件（下文），不改变现有默认签名，不宣称支持 Wi-Fi Direct 或 USB。
- T02：原有 CarPlayPanePreviewController 的拖拽、缩放、对齐、微调、撤销、预设等编辑能力接入独立本地物理布局。CarPlay、电池和可选独立状态区作为同一个草稿事务保存；使用既有 DisplayViewArea 输出键扩展格式、原有 LayerPlan/CarPlayPanePlacement/Surface/BMS/HID。保留旧自适应预设记录。运行时需物理尺寸完全一致、原有本机横屏条件、实测安全区、最小触控尺寸、BMS 可用；不匹配恢复原布局，不影响协议画布。未恢复取消的音乐/电话/导航独立卡片。存储、投影、触控及拒绝错误区域的纯 Swift 回归通过，Apple UIKit 编译与实测仍未完成。

## 可选 iPhone Wi-Fi 加入签名配置

默认签名保持原样。具有 Hotspot Configuration capability 且对应 provisioning profile 授权的 App ID 可使用现有 Xcode build setting：

- `TDS_WIFI_ENTITLEMENTS=App/AutomotiveHotspot.entitlements`（仅 Hotspot Configuration）
- 如果签名同时授权 Access WiFi Information：`TDS_WIFI_ENTITLEMENTS=App/AutomotiveHotspotWiFiInfo.entitlements`，仅在需要原有 Wi-Fi 名称检测时另传 `TDS_WIFI_NAME_DETECTION=YES`。

上述是可选配置而非签名成功证明。未授权的安装方式继续手动入网；不修改签名团队或自动申请权限。iOS 实机、系统授权、有效配置描述文件均未测试。

## 验证边界

测试输出见交付工作区 Test-Logs/working-source。原版移植、设置融合、汽车配置、既有 12 次本地 TCP、身份/Legacy、Swift 语法解析通过。严格上游审计仍返回 1：64 与 68 档的已批准差异，headUnitConnectionSections/instrumentQRRows 方法差异、车型文件与上游存在既有扩展差异；208 字面声明无缺失、8 条根入口均存在。Apple SDK 完整编译、Windows、一切实车与全量 Core/BMS 未在本工作区通过。真实车辆身份自动识别、视频直传、自动配网/USB、原生音频及麦克风仍未完成。
