# 源码构建说明 / Build from source

当前已验证构建基线为 DerPlay **0.0.1（Build 18）R365**。R365 已在 GitHub Actions / Xcode 26.2 / iOS 26 SDK 环境完成 unsigned IPA 构建（main commit `5b41cb5`，workflow 耗时约 8 分 38 秒，产物约 4.47 MB）。R366 正在整合历史构建验证脚本并精简公开工具目录，R366 自身仍须独立执行 CI 编译。真机验收仍待完成。应用版本与构建号仅来自 `App/Info.plist`。

GitHub Actions 使用 iOS 26 SDK 或更新版本的 Xcode；本地构建建议使用一致工具链。最低部署目标为 iOS/iPadOS 16.0。项目包含中英文界面资源、浏览器接收页、支持名单资源及完整第三方许可。请从同一版本的标签或源码附件构建，不混用其他版本的 Swift 文件和资源。

```sh
python3 Tools/generate_project.py
xcodebuild -project TDSCarKit.xcodeproj -scheme TDSCarKit \
  -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath build/source
```

用于自己的设备时，在 Xcode 设置自己的开发团队与 Bundle ID 并签名。生成脚本保留本地选择，也可用 `TDS_DEVELOPMENT_TEAM` 与 `TDS_BUNDLE_IDENTIFIER` 配置。源码的开发团队为空，不包含 Apple 签名材料。

源码不包含配件认证身份、私钥或证书。没有身份仍可编译，但实际本机 CarPlay 连接需要有效身份。可把自己的 `certificate.p7b`、`leaf.cer`、`private.x963` 放到 `App/BundledIdentity/` 后重新生成工程，或通过 `Documents/IdentityImport` 导入 Keychain。本源码候选不保证任何已发布 IPA 的身份资源配置；身份材料不属于代码许可证的授权范围。请勿将凭据提交到公开仓库。

English: use the same source revision and bundled resources. Run the commands above for an unsigned arm64 Release build, or configure your own team and bundle identifier for device signing. Accessory credentials and Apple signing material are excluded. The project can compile without credentials, but a working CarPlay session requires a valid accessory identity. Local identity resources can be staged before running the generator; they must not be committed to a public repository.

The combined distribution is AGPL-3.0-only. See `LICENSE`, `THIRD_PARTY_NOTICES.txt`, `LICENSES`, `ThirdParty`, `App/KCP-LICENSE.txt` and `App/ANTBMS-LICENSE.txt`.
