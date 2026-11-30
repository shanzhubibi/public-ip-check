# Public IP Check

查看当前查询使用的公网 IPv4、上一次变化和可选归属地。适合观察切换网络或代理时出口是否变化。首个公开版本为 **v1.6.0**，提供源码自行构建。

## 下载与安装

Public IP Check 按 MIT 许可证开源，源码与安装包均免费。Windows x64 的 `.exe` 和 Ubuntu x64 的 `.deb` 正在验收，公开版本会放在 [GitHub Releases](https://github.com/shanzhubibi/public-ip-check/releases)。

macOS 目前提供下方的源码构建方式。面向普通用户的安装包暂缓，因为我们还没有 Apple Developer ID，无法给下载包做 Apple 签名与公证。源码仍支持 Apple 芯片与 Intel Mac。

## 平台支持

| 平台 | 目标 | 当前验收 |
|---|---|---|
| macOS | 14+，Apple 芯片与 Intel | 本机和 Apple 芯片、Intel 的 GitHub Actions 均通过双架构构建；Apple 芯片本机用示例 IP 验证菜单栏。macOS 14 与 Intel 桌面待验收 |
| Windows | Windows 11 25H2 / 26H2，x64 | Windows Server 2025 x64 的 CI 测试和 NSIS 安装包构建通过；Windows 11 桌面待验收 |
| Linux | Ubuntu Desktop 24.04 / 26.04 LTS，x64 | Ubuntu 24.04 x64 的 CI 测试和 `.deb` 构建通过；实际桌面待验收 |

macOS 把 IP 直接显示在菜单栏。Windows 点托盘图标打开详情，Linux 从托盘菜单打开。Linux 没有 StatusNotifierItem 托盘宿主时会打开普通窗口，关窗即退出。

## 从源码运行

**macOS** 需要 macOS SDK 和 Swift 6 工具链（Command Line Tools 或完整 Xcode）。从仓库根目录运行：

```sh
./macos/build.sh
open "macos/dist/Public IP Check.app"
```

脚本使用本机临时签名。构建产物适合在构建机器运行。已存在的同名构建可通过传入一个新的输出目录避开。

**Windows 和 Ubuntu** 需要 [Rust 1.100.1](https://rustup.rs/) 和 [Tauri 系统前置工具](https://v2.tauri.app/start/prerequisites/)。Windows 安装 Visual Studio C++ Build Tools 及 WebView2 Runtime。Ubuntu 安装：

```sh
sudo apt-get update
sudo apt-get install build-essential pkg-config libssl-dev libwebkit2gtk-4.1-dev libxdo-dev libayatana-appindicator3-dev librsvg2-dev
```

在对应目标系统的终端里运行：

```sh
cd desktop/src-tauri
cargo run --locked
```

Windows 和 Linux 的窗口右下角有退出按钮，托盘菜单也提供退出。 macOS 通过「⋯」退出。三端的自动刷新间隔可设为 30 秒、1 分钟或 5 分钟。

## 隐私与代理

- 使用 ipify 查询 **这一次请求所走的公网 IPv4**。按应用、域名或协议分流时，其他网站的出口可以不同。
- 归属地默认关闭。开启时才把已测得的 IPv4 发送给 GeoJS。位置是 IP 数据库的估算值。
- 隐藏 IP 会同时遮住当前和上次变化的完整地址，并暂停复制。具体联网与数据保留见 [PRIVACY.md](PRIVACY.md)。

## 测试与发布

`./macos/test.sh` 运行 Mac 的确定性测试。Windows 或 Ubuntu 在 `desktop/src-tauri` 运行 `cargo test --locked`。Swift 与 Rust 共用同一份测试数据，测试不会请求真实 IP 查询端点。CI 自动构建、测试、生成候选安装包并审计 Rust 依赖。桌面验收按 [发布检查](RELEASE.md) 完成。

安装包按平台独立验收与发布。GitHub Actions 中的测试产物用于验收，面向用户的下载入口见上方。

## English quick start

Public IP Check shows the public IPv4 used by its lookup. Location is optional and off by default. On macOS use the menu bar. On Windows click the notification-area icon. On Ubuntu use the tray menu or the regular window when a tray host is unavailable.

Windows x64 and Ubuntu x64 installers are being tested for GitHub Releases. macOS is available as a source build while Developer ID signing and Apple notarization are pending.

Build on macOS with `./macos/build.sh` and open `macos/dist/Public IP Check.app`. On Windows or Ubuntu follow the [Tauri prerequisites](https://v2.tauri.app/start/prerequisites/), then run `cargo run --locked` from `desktop/src-tauri`. See the matrix above for what is targeted and what has actually been tested.

MIT · [License](LICENSE) · [Third-party software](THIRD_PARTY.md) · [Vulnerability reporting](SECURITY.md)
