# 第三方软件

macOS 客户端使用 Apple 系统框架。Windows 和 Linux 客户端依赖 Tauri 及官方托盘/剪贴板/登录启动插件、Reqwest、Serde、Tokio；Linux 另外使用 zbus。直接依赖及版本要求见 `desktop/src-tauri/Cargo.toml`，精确版本和来源见 `desktop/src-tauri/Cargo.lock`。Cargo 下载的依赖继续使用上游许可证。

在制作二进制发行包时，按目标系统从锁文件生成依赖清单，并把再分发所需的许可证及通知文本一起放入发行包。原创应用图标和本仓库代码见 [MIT LICENSE](LICENSE)。
