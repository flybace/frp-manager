# FRPS Manager

Linux VPS 服务端安装和 SSH 管理工具。使用 POSIX sh 和官方 FRPS 0.72.1，按目标架构校验 SHA-256。无需安装客户端组件。

## 一键安装

SSH 登录 VPS 后以 root 执行。安装成功后输入 `frp` 打开菜单。

```sh
(f=$(mktemp) && curl -fsSL https://raw.githubusercontent.com/flybace/frp-manager/main/install.sh -o "$f" && sh "$f" install)
```

这条命令也适用于装过旧版的服务器：它会备份并替换 `/usr/local/bin/frp`，运行中的 FRPS、配置和自启设置保持原样。然后执行 `hash -r`、`frp version` 和 `frp` 核对版本和菜单。只更新管理命令也可用下载后的 `sh install.sh update-manager`。

也可以从本地脚本运行。root 用户可省略 sudo。

```sh
sh install.sh probe
sudo sh install.sh install
sudo frp
```

探针只读，显示系统、架构、服务管理器、包管理器和缺失工具。支持路径为运行中的 systemd（如 Debian、Ubuntu、Rocky、AlmaLinux、Fedora、Arch）和 OpenRC（如 Alpine）。支持 amd64、arm64、armv6/7、riscv64、loong64。其他架构和没有受支持 init 的环境会停止安装。缺失工具需先用系统包管理器补齐。下载需要可访问 GitHub Releases 的 HTTPS 环境。

首次安装请在终端交互运行。输入供 FRPC 使用的公网地址（有 NAT 时请填实际公网 IP 或域名），通信端口默认为 7000。可沿用已有客户端 Token，留空则随机生成。成功后会直接显示客户端连接地址、Token、启用的反代端口及管理面板信息，可随时运行 `frp info` 重查。

HTTP 和 HTTPS 透传默认关闭。新装时网页面板默认监听服务器的 `127.0.0.1:7500`，输入 `0` 可关闭。在自己的电脑运行 `ssh -N -L 7500:127.0.0.1:7500 user@vps`，再打开 `http://127.0.0.1:7500`。面板有独立的用户名和密码。

要通过服务器公网 IPv4 直接访问，先用菜单 8 设置公网地址，再选 16 切换公网访问。菜单 7 会显示完整的 HTTP 地址。公网模式需要面板用户名和密码，且应在 VPS 防火墙和安全组中把面板 TCP 端口限制为自己的来源 IP，因为 HTTP 登录未加密。菜单 17 可切回本机监听。设置公网地址本身只影响连接说明，不会改变面板的监听方式。

安装器不会修改防火墙或云安全组。按需放行通信端口、HTTP/HTTPS 和客户端实际申请的 TCP/UDP 映射端口。默认未限制映射端口范围。

直接运行 `frp` 打开菜单，顶部显示连接地址、已启用的反代端口和面板地址。Token 和面板密码通过菜单 7 或 `frp info` 查看。已安装的实例可选「10. 启用网页面板」，再选「9. 检查网页面板」核对 HTTP 响应。面板设置生效前会备份配置，运行中的服务需要确认重启。

已有安装如果客户端使用 `type=https`，可在菜单选择「18. 设置 HTTPS 入口」，输入客户端访问的公网 HTTPS 端口（通常为 443）。工具会保留现有 Token 和其他端口，先用 FRPS 校验新配置，再重启服务。也可执行 `frp https` 完成同一操作。完成后用 `frp info` 核对 `HTTPS 反代入口`，用 `frp verify` 核对配置。

确需同时重装 FRPS 服务程序时，运行 `sh install.sh reinstall`。它会保留原配置、Token、端口和自启设置。重装失败会尝试恢复旧文件。卸载前需确认，配置和凭据保存在 `/opt/frps-manager.uninstalled.*`。系统发现其他来源的 FRP 安装时会停下，保留原服务和文件。

管理命令为 `frp start|stop|restart|status|log|enable|disable|verify|info|endpoint|https|panel|panel-on|panel-off|panel-public|panel-local|reinstall|uninstall`。info 会明文显示凭据。配置位于 `/opt/frps-manager/frps.toml`，修改后先 verify 再 restart。服务以 root 运行。

本地运行 `sh test.sh` 检查交互配置，可附加官方 frps 可执行文件路径进行 TOML 验证。GitHub Actions 配置了 Ubuntu 安装和启停测试。OpenRC、其他架构和发行版仍需实机验证。
