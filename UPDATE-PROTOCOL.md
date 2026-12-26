# DerPlay iOS 更新协议

当前产品标识为 `DerPlay`，平台 `ios`，仓库 `personroad/DerPlay`。当前源码 0.9.9 Build001，正式发布标签由实际 IPA 的版本及整数 Build 决定，例如 `v0.9.9-build1`，候选编译不自动发布。

`App/AppReleaseService.swift` 读取稳定 Release 的 `ios-update.json`，核对产品、平台、版本、标签、Build、文件名、大小及 SHA256；检查及重试的现行间隔分别为24小时和15分钟。更新排序按 Build，保留已有合法旧标签解析。下载后需授权签名安装。

`Tools/make_ios_update.py` 从实际 IPA 读取 Info.plist，并生成元数据：

```sh
python3 Tools/make_ios_update.py /path/DerPlay-unsigned.ipa --notes /path/notes.md --output ios-update.json
```

本工具不上传、不发布、不签名。旧 CarWithin 更新说明留存在历史提交和私有交接备份中，不再作为现行产品文档。
