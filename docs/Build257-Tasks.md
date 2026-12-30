# 0.9.9 Build257 — 一键上传与仓库重建恢复

本轮经用户要求直接修复并交付；只修改Windows部署工具、回归测试、版本与台账，不更改Build256三Job/单Mac架构、业务功能或历史门禁。基线 `7096455264da682bd6a04d8508cafb05ef31dd0c`。

现场证据：首次空仓库全历史上传7.94 MiB，Schannel `curl 65 unable to rewind`、HTTP/1.1+64 MiB后 `curl 56 missing close_notify`，OpenSSL仍 `unexpected eof`。SSH 443可达且服务器指纹匹配，但用户此前 `Permission denied (publickey)`，尚无成功的SSH认证/上传证据。最后一次报错是工作区未跟踪 `cd`、`git`，此时尚未开始Git上传。两类问题分开处理。

| 编号 | 本轮实现/状态 |
|---|---|
| CI-PUSH-01 | 先核实远端main SHA；一致则跳过上传。 |
| CI-PUSH-02 | 分类识别RPC、Schannel、EOF及不可重试拒绝；仅打印不含凭据的诊断。 |
| CI-PUSH-03 | 每次上传（包括非零退出）后重新查询远端引用；以目标SHA为准。 |
| CI-PUSH-04 | 进程级HTTP/1.1兼容传输。 |
| CI-PUSH-05 | 兼容上传采用64 MiB POST缓冲；不修改全局配置。它不是网络中断的万能修复。 |
| CI-PUSH-06 | HTTPS兼容、OpenSSL回退，必要时已认证SSH；最多3次推送，未知远端状态或明确拒绝立即停止。 |
| CI-PUSH-07 | 原子保存请求，重复配置的未确认/活跃请求按真实Run ID匹配；触发返回异常不重复发送。完成的任务可显式再编译。 |
| CI-PUSH-08 | 再选菜单时自动核对已上传提交及保存请求，保留旧记录。 |
| CI-PUSH-09 | TLS验证、严格SSH主机验证、私有仓库确认、仅快进、禁止隐式URL重写和额外标签推送。 |
| CI-PUSH-10 | 本地真实裸Git仓库 + 模拟连接中断、回执丢失、明确拒绝、状态未知、认证回退的测试。 |
| CI-PUSH-11 | ls-remote严格区分空仓库、有main、无main但已有其他引用。 |
| CI-PUSH-12 | 首次完整上传与增量快进分别提示。 |
| CI-PUSH-13 | 首次上传直接使用进程级兼容参数和已有gh凭据，不要求手工设置。 |
| CI-PUSH-14 | 拒绝无法证明为已验证提交祖先的远端main，不合并不相关历史。 |
| CI-PUSH-15 | 通过gh API确认仓库ID、私有性、权限；Actions明确关闭则停止，权限接口不可读时以工作流可用性为准。 |
| CI-PUSH-16 | SSH 443仅使用已存在并可非交互认证的专用密钥或默认密钥/agent；不自动生成、注册密钥或接受未知主机。 |
| CI-PUSH-17 | 保存仓库ID，检测同名重建后归档旧请求，避免旧Run ID误用；历史无ID记录保留旧兼容。 |
| CI-PUSH-18 | 空仓库真实本地推送及完整dispatch模拟；远端仓库重建状态回归。 |
| CI-PUSH-19 | 仅未跟踪文件的工作区自动整体移动至Workspace/Backups，再从Bundle恢复；已跟踪/暂存变更仍拒绝覆盖。 |
| CI-PUSH-20 | 保留原22项独立协议门禁与19项F04门禁及菜单4/5；新增上传回归并入原deployment门禁，历史矩阵夹具更新以适配新真实仓库预检。 |

验证边界：本地实际 Git bundle、裸仓库push、文件恢复、交付校验；GitHub API/HTTPS/SSH故障使用受控夹具，不代表真实网络、Windows CMD、macOS或GitHub Runner验收。没有远程推送。用户既有网络路径持续中断时，工具只能在可用通道内自动恢复，不能保证网络必然恢复；不得绕过TLS、强推、修改系统代理或自动添加账户SSH密钥。

使用：解压全新目录，双击 DerPlay-OneClick.cmd，菜单6，Y/Y/N。无需单独设置postBuffer、HTTP版本或SSH；使用已登录gh。若所有安全通道仍不可用，保留文件及远端状态，清晰提示；更换可用网络后重新选择原菜单即可。新仓库需私有、空仓库或本历史祖先，Actions启用。不可删除/强推远端。下一轮 DerPlay0.9.9bulid258。
