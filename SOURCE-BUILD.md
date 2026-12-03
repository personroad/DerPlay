# 源码构建说明 / Build from source

当前开发检查点：DerPlay 0.0.1 Build18 R396（本地候选，未正式交付）。真实屏幕比例、连接前原生横屏安全区测量、App 原生方向协调、安全操作区预览与 HID 映射候选；本机预览抑制 BMS 卡片，首页滚动手势依赖固定在预览容器。Linux 206 个模块分 10 组回归 748/748 通过，成功组耗时 102.435s；Swift 触控模拟 2137 条断言、修改源码语法、Preflight、当前源码清单通过。R395 真机壁纸到边、整机方向、退出后触控及区域设置仍未验收；R396 未执行 Apple SDK 编译及真机，不代表修复已获验收。未修改线上仓库。应用版本与构建号仅来自 `App/Info.plist`。

GitHub Actions 使用 iOS 26 SDK 或更新版本的 Xcode。工作流固定 `actions/checkout` v7.0.1（`3d3c42e5aac5ba805825da76410c181273ba90b1`）与 `actions/upload-artifact` v7.0.2（`cf430e030ddbb5b0abf93d22962f4752f3646cd9`）的完整提交 SHA。最低部署目标为 iOS/iPadOS 16.0。构建时必须使用同一版本源码与资源。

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
