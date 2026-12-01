# 第三方软件

macOS 客户端使用 Apple 系统框架。Windows 和 Linux 客户端依赖 Tauri 及官方托盘/剪贴板/登录启动插件、Reqwest、Serde、Tokio；Linux 另外使用 zbus。直接依赖及版本要求见 `desktop/src-tauri/Cargo.toml`，精确版本和来源见 `desktop/src-tauri/Cargo.lock`。Cargo 下载的依赖继续使用上游许可证。

## v1.6.1 Windows 和 Ubuntu 安装包

[第三方许可压缩包](https://github.com/shanzhubibi/public-ip-check/releases/download/v1.6.1/public-ip-check-1.6.1-third-party-notices.zip)提供组件清单、上游原始许可证和通知、MPL 对应源码压缩包及来源链接。Windows 的清单覆盖 NSIS、Tauri 的 NSIS 辅助 DLL 和静态 WebView2 加载器。Ubuntu 的清单覆盖随包附带的 Tauri GStreamer 插件。两个含许可的安装包 ZIP 均收录完整许可文件。

## v1.6.0 Windows 和 Ubuntu 安装包

[第三方许可压缩包](https://github.com/shanzhubibi/public-ip-check/releases/download/v1.6.0/public-ip-check-1.6.0-third-party-notices.zip)提供组件清单、上游原始许可证和通知、MPL 对应源码压缩包及来源链接。Windows 的清单覆盖 NSIS、Tauri 的 NSIS 辅助 DLL 和静态 WebView2 加载器。Ubuntu 的清单覆盖随包附带的 Tauri GStreamer 插件。两个含许可的安装包 ZIP 均收录完整许可文件。

## 后续版本

按 `Cargo.lock` 和实际构建选项核对每个发布平台的依赖图，包括 Tauri 打包器另外带入的组件。保留上游原始许可和通知文本，并给需要提供源码的组件列出与二进制匹配的源码。发布前把项目 MIT 许可证和第三方通知一起放入分发包，校验 ZIP 中的安装包与通过验收的文件 SHA-256 一致。在 Releases 提供许可附件及按平台区分的下载链接。
