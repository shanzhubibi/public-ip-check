# Public IP Check

支持 Apple 芯片与 Intel Mac 的原生菜单栏应用。打开应用后，菜单栏显示国家／地区代码和公网 IPv4。点击可查看归属地、复制 IP、立即刷新或调整刷新间隔。再次点击菜单栏 IP，或点击弹层外部，即可收起。

- 「最近变化」显示本次运行检测到的最近一次 IPv4 变化，包含检测时间和前后地址。
- 点击眼睛按钮可同时隐藏菜单栏和弹层里的 IP 数字。隐藏期间暂停复制。
- 「⋯ → 登录时启动」使用 macOS 的登录项管理。需要批准时，弹层会显示进入系统设置的入口。

## 本机构建

需要 macOS 14 或更新版本及 Apple Command Line Tools，编译器需支持 Swift 6。解压源码后，在源码目录运行：

```sh
./build.sh
open "dist/Public IP Check.app"
```

也可以传入输出目录，比如 `./build.sh ./output`。同名应用已存在时，脚本会要求使用另一个目录。构建产物使用本机临时签名。

## 数据与联网

应用通过 HTTPS 向 ipify 查询 IPv4，失败或超时时自动尝试 Cloudflare 的 `ipv4.icanhazip.com`。两次查询都遵循系统网络设置，返回值反映查询实际走的网络出口。查询服务能够看到公网出口 IPv4 和请求时间。归属地默认关闭。开启后，应用会通过 HTTPS 将该公网 IPv4 交给 GeoJS 查询大致归属地。查询成功后，IP 不变时会在内存中复用结果，至多每小时重新查询一次。归属地为 IP 数据库估算值。应用只在内存中保留最近一次成功的结果和最近一次出口变化。本地偏好保存刷新间隔和隐藏状态。

## 图标

`Assets/AppIcon.icns` 是打包用的图标。可用 `swift Assets/RenderIcon.swift icon.png` 重新导出 1024 × 1024 的 PNG。
