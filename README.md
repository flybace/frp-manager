# FRPS Manager

Linux VPS 服务端安装和 SSH 管理工具。使用 POSIX sh 和官方 FRPS 0.72.1，按目标架构校验 SHA-256。无需安装客户端组件。

## 一键安装

SSH 登录 VPS 后以 root 执行。安装成功后输入 `frp` 打开菜单。

```sh
(f=$(mktemp) && curl -fsSL https://raw.githubusercontent.com/flybace/frp-manager/main/install.sh -o "$f" && sh "$f" install)
```

也可以从本地脚本运行。root 用户可省略 sudo。

```sh
sh install.sh probe
sudo sh install.sh install
sudo frp
```

探针只读，显示系统、架构、服务管理器、包管理器和缺失工具。支持路径为运行中的 systemd（如 Debian、Ubuntu、Rocky、AlmaLinux、Fedora、Arch）和 OpenRC（如 Alpine）。支持 amd64、arm64、armv6/7、riscv64、loong64。其他架构和没有受支持 init 的环境会停止安装。缺失工具需先用系统包管理器补齐。下载需要可访问 GitHub Releases 的 HTTPS 环境。

首次安装请在终端交互运行。输入供 FRPC 使用的公网地址（有 NAT 时请填实际公网 IP 或域名），通信端口默认为 7000。可沿用已有客户端 Token，留空则随机生成。成功后会直接显示客户端连接地址、Token、启用的反代端口及管理面板信息，可随时运行 `frp info` 重查。

HTTP、HTTPS 透传及本机面板默认关闭。面板启用后可用 SSH 转发，例如 `ssh -L 7500:127.0.0.1:7500 user@vps`，然后在本机浏览器打开 `http://127.0.0.1:7500`。面板账号与客户端 Token 分开。

安装器不会修改防火墙或云安全组。按需放行通信端口、HTTP/HTTPS 和客户端实际申请的 TCP/UDP 映射端口。默认未限制映射端口范围。

直接运行 `frp` 打开菜单。检测到本工具管理的实例时，可查看状态、启停、重装或备份卸载。运行新版 `sh install.sh reinstall` 可升级旧版管理器，保留原配置、Token、端口和自启设置。重装失败会尝试恢复旧文件。卸载前需确认，配置和凭据保存在 `/opt/frps-manager.uninstalled.*`。系统发现其他来源的 FRP 安装时会停下，保留原服务和文件。

管理命令为 `frp start|stop|restart|status|log|enable|disable|verify|info|endpoint|reinstall|uninstall`。info 会明文显示凭据。配置位于 `/opt/frps-manager/frps.toml`，修改后先 verify 再 restart。服务以 root 运行。

本地运行 `sh test.sh` 检查交互配置，可附加官方 frps 可执行文件路径进行 TOML 验证。GitHub Actions 配置了 Ubuntu 安装和启停测试。OpenRC、其他架构和发行版仍需实机验证。
