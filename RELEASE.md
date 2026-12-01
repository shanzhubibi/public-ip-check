# 发布检查

## 源码交付

1. 核对待发布 GitHub 账号、仓库名、版权署名和文件清单。发布范围包括源码、构建与测试脚本、文档和原创图标。
2. 检查暂存区和准备发布的提交历史，筛除真实 IP、个人路径、订阅、证书、公证凭据、日志和工作目录。测试仅用文档地址。
3. 使用公开仓库的三端 CI 验证首次构建。将每个目标的构建结果和实际桌面测试分别写入 README。
4. 经仓库所有者批准后推送源码、确认已开启私密漏洞报告并打对应版本的源码标签。各平台安装包在对应桌面验收完成后单独发布。

## 桌面验收

- macOS：至少在 macOS 14 及较新的系统验收，覆盖 Apple 芯片与 Intel。确认菜单栏、弹层、点击外部关闭、深浅模式、休眠唤醒和官方登录项。用 `lipo -archs` 核对两种架构。
- Windows：在 Windows 11 25H2 与 26H2 x64 检查 WebView2、单击托盘、关闭窗口由托盘维持刷新、退出、登录启动及系统代理。
- Ubuntu：在 Ubuntu 24.04 与 26.04 x64 桌面检查托盘菜单、缺少托盘时的普通窗口、登录启动、退出与代理。
- 三端共通：验证手动和定时刷新、断网保留旧结果并恢复、变化只保留一条、IP 隐藏时辅助功能与剪贴板边界、GeoJS 默认无请求、同意后请求、关闭后的在途数据清除。登录启动在独立测试帐号或虚拟机内验证注销再登录。

## 未来正式安装包

- Mac：Developer ID Application 签名、Hardened Runtime、公证、staple 及 Gatekeeper 检查。Windows：每用户 NSIS 安装，签名应用和安装器，并检查已签名产物。Ubuntu：在最老支持的基线上生成 amd64 `.deb`，在两版 Ubuntu 干净安装和卸载。在 Windows 或 Ubuntu 的 `desktop/` 运行 `npm ci` 后，分别使用 `npm run package:windows` 或 `npm run package:ubuntu`。
- 在有明确签名授权后才配置签名凭据。签名环境仅由受保护的发布流程访问，普通 PR CI 使用只读权限。发布与源码标签对应的产物、第三方许可文件和 SHA-256。

[Apple 公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) · [Windows 代码签名](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)

## v1.6.1 依赖审计记录

2026-12-01 的 RustSec 锁文件扫描通过，未报告已知漏洞，报告了 4 条停止维护提醒，涉及传递依赖 `chrono`、`zbus_names`、`zvariant`、`zvariant_derive`。后续发版前重新运行审计并检查上游依赖更新。[v1.6.1 审计日志](https://github.com/shanzhubibi/public-ip-check/actions/runs/46661187769/job/142690863060)
