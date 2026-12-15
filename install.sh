#!/bin/sh
set -eu
umask 077
version=0.72.1
base=/opt/frps-manager
cfg=$base/frps.toml
cli=/usr/local/bin/frp
die() { echo "$*" >&2; exit 1; }
has() { command -v "$1" >/dev/null 2>&1; }

platform() {
    case "$1" in
        x86_64|amd64) arch=amd64; digest=2cd1ea94ad059d457d52a74a5346fa7807ed196187405e834f5547df20ee4394 ;;
        aarch64|arm64) arch=arm64; digest=3e871c34999cc25a20078fe3ccd3e58c6bdd339abe7a07320c5431cb08f0ce2d ;;
        armv6l|armv7l|armv8l) arch=arm; digest=a94b9b2d1fb7e585b02fac06de99c576b54547c3cac0a1494b212fb1f87f17c7 ;;
        riscv64) arch=riscv64; digest=d6c742973095e28888fa7b3cf6090e1df7cfa8072fe836e84531133bf4ca1b22 ;;
        loongarch64) arch=loong64; digest=8eff081278388a32ca9bad1413770fb0a318af7d4eb7377e8e8cc8bac1a74de9 ;;
        *) arch=unsupported ;;
    esac
}

probe() {
    kernel=$(uname -s)
    machine=$(uname -m)
    platform "$machine"
    os=$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null || :)
    init=unknown
    if [ -d /run/systemd/system ] && has systemctl; then
        init=systemd
        unit=/etc/systemd/system/frps.service
    elif [ -d /run/openrc ] && has rc-service && has rc-update; then
        init=openrc
        unit=/etc/init.d/frps
    fi
    pkg=unknown
    for p in apk apt-get dnf yum zypper pacman opkg; do
        if has "$p"; then pkg=$p; break; fi
    done
    echo "系统 ${os:-$kernel} | CPU $machine → $arch | 服务 $init | 包管理 $pkg"
    missing=
    for p in tar gzip sha256sum od tr awk; do
        has "$p" || missing="$missing $p"
    done
    if ! has curl && ! has wget; then missing="$missing curl"; fi
    [ -z "$missing" ] || echo "缺少工具 $missing"
}

ask() {
    printf '%s [%s] ' "$1" "$2" >&2
    IFS= read -r answer || die "输入已结束"
    answer=${answer:-$2}
}
port() {
    while :; do
        ask "$1" "$2"
        case "$answer" in
            0) [ "$2" = 0 ] && return 0 ;;
            ''|0*|*[!0-9]*|??????*) ;;
            *)
                if [ "$answer" -le 65535 ]; then
                    case " $used " in
                        *" $answer "*) echo "端口重复" >&2; continue ;;
                    esac
                    if [ -r /proc/net/tcp ] && awk -v p="$(printf '%04X' "$answer")" '
                        $4=="0A" && $2 ~ (":" p "$") {found=1}
                        END {exit !found}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; then
                        echo "端口已被监听" >&2
                        continue
                    fi
                    used="$used $answer"
                    return 0
                fi ;;
        esac
        echo "端口无效" >&2
    done
}

secret() {
    printf '%s（回车随机生成） ' "$1" >&2
    if [ -t 0 ]; then
        saved=$(stty -g)
        trap 'stty "$saved"; exit 1' INT TERM HUP
        stty -echo
    fi
    eof=0
    IFS= read -r answer || eof=1
    if [ -t 0 ]; then
        stty "$saved"
        trap - INT TERM HUP
    fi
    echo >&2
    [ "$eof" = 0 ] || die "输入已结束"
    if [ -z "$answer" ]; then
        answer=$(od -An -N24 -tx1 /dev/urandom | tr -d '[:space:]')
        [ "${#answer}" = 48 ] || die "随机数生成失败"
    fi
}
quote() { printf '%s' "$1" | sed 's/\\/\\\\/g;s/"/\\"/g'; }

configure() {
    used=
    port "FRPC 连接端口" 7000
    bind=$answer
    secret "客户端认证 Token"
    token=$answer
    port "HTTP 域名反代端口，0 关闭" 0
    http=$answer
    port "HTTPS 透传端口，0 关闭" 0
    https=$answer
    public=$used
    port "本机面板端口，0 关闭" 0
    panel=$answer
    if [ "$panel" != 0 ]; then
        ask "面板用户名" admin
        user=$answer
        secret "面板密码"
        password=$answer
    fi
    {
        printf 'bindPort = %s\nauth.method = "token"\nauth.token = "%s"\n' "$bind" "$(quote "$token")"
        printf 'vhostHTTPPort = %s\nvhostHTTPSPort = %s\n' "$http" "$https"
        if [ "$panel" != 0 ]; then
            printf 'webServer.addr = "127.0.0.1"\nwebServer.port = %s\n' "$panel"
            printf 'webServer.user = "%s"\nwebServer.password = "%s"\n' "$(quote "$user")" "$(quote "$password")"
        fi
    } > "$1"
}

service_action() {
    if [ "$init" = systemd ]; then
        systemctl "$1" frps.service --no-pager
    else
        case "$1" in
            enable) rc-update add frps default ;;
            disable) rc-update del frps default ;;
            *) rc-service frps "$1" ;;
        esac
    fi
}
running() {
    if [ "$init" = systemd ]; then
        systemctl is-active --quiet frps.service
    else
        rc-service frps status >/dev/null
    fi
}
write_unit() {
    if [ "$init" = systemd ]; then
        printf '%s\n' '[Unit]' 'Description=FRPS Manager' 'After=network.target' \
            '[Service]' "ExecStart=$base/frps -c $cfg" 'Restart=on-failure' \
            'RestartSec=5' 'NoNewPrivileges=true' 'ProtectSystem=strict' \
            'ProtectHome=true' 'PrivateTmp=true' 'CapabilityBoundingSet=CAP_NET_BIND_SERVICE' \
            '[Install]' 'WantedBy=multi-user.target' > "$unit"
        chmod 644 "$unit"
        systemctl daemon-reload
    else
        printf '%s\n' '#!/sbin/openrc-run' "command=$base/frps" "command_args=\"-c $cfg\"" \
            'command_background=yes' 'pidfile=/run/frps.pid' \
            "output_log=$base/frps.log" "error_log=$base/frps.log" \
            'depend() { need net; }' > "$unit"
        chmod 755 "$unit"
    fi
}

rollback() {
    set +e
    if [ "$registered" = yes ]; then
        service_action stop
        service_action disable
        rm -f "$unit"
        if [ "$init" = systemd ]; then systemctl daemon-reload; fi
    fi
    if [ "$copied" = yes ]; then rm -f "$cli"; fi
    rm -rf "$base"
}
install_server() {
    [ -z "$missing" ] || die "请先用 $pkg 补齐上述依赖"
    [ -f "$0" ] || die "请先下载 install.sh 再执行"
    for file in "$base" "$cli" "$unit" /etc/init.d/frps /usr/lib/systemd/system/frps.service /lib/systemd/system/frps.service; do
        if [ -e "$file" ] || [ -L "$file" ]; then die "已有 $file，停止安装"; fi
    done
    if has frp || has frps; then die "已有 frp 或 frps 命令，停止安装"; fi
    (umask 022; mkdir -p /opt /usr/local/bin)
    registered=no
    copied=no
    mkdir "$base"
    trap rollback EXIT
    configure "$cfg"
    ask "开机自启？(y/n)" y
    auto=$answer
    dir=frp_${version}_linux_$arch
    url=https://github.com/fatedier/frp/releases/download/v$version/$dir.tar.gz
    archive=$base/core.tar.gz
    echo "下载官方 FRPS $version ($arch)"
    if has curl; then
        curl -fL --retry 2 --connect-timeout 15 "$url" -o "$archive"
    else
        wget -O "$archive" "$url"
    fi
    printf '%s  %s\n' "$digest" "$archive" | sha256sum -c - || die "下载校验失败"
    tar -xzf "$archive" -C "$base" "$dir/frps"
    mv "$base/$dir/frps" "$base/frps"
    rmdir "$base/$dir"
    rm "$archive"
    chmod 700 "$base/frps"
    "$base/frps" verify -c "$cfg"
    copied=yes
    cp "$0" "$cli"
    chmod 755 "$cli"
    registered=yes
    write_unit
    service_action start
    sleep 2
    running || die "启动检查失败，正在撤销安装"
    case "$auto" in n|N|no) ;; *) service_action enable ;; esac
    trap - EXIT
    echo "FRPS 已启动。管理命令 frp，查看凭据 frp info"
    echo "请核对防火墙和云安全组 TCP 端口 $public（面板 $panel 仅本机，无需放行）"
}

main() {
    probe
    action=${1:-}
    [ "$action" != probe ] || return 0
    [ "$kernel" = Linux ] && [ "$arch" != unsupported ] || die "暂不支持此系统或架构"
    [ "$init" != unknown ] || die "需要运行中的 systemd 或 OpenRC"
    [ "$(id -u)" = 0 ] || die "请使用 root 或 sudo 执行"
    if [ -z "$action" ] && [ ! -f "$cfg" ]; then action=install; fi
    if [ "$action" = install ]; then install_server; return; fi
    [ -f "$cfg" ] && [ -f "$unit" ] || die "找不到本工具的安装记录"
    if [ -z "$action" ]; then
        echo "FRPS 管理 | 1 启动  2 停止  3 重启  4 状态  5 日志"
        echo "6 开机自启  7 取消自启  8 显示配置和密码  9 验证配置  0 退出"
        ask "请选择" 4
        case "$answer" in
            1) action=start ;; 2) action=stop ;; 3) action=restart ;;
            4) action=status ;; 5) action=log ;; 6) action=enable ;;
            7) action=disable ;; 8) action=info ;; 9) action=verify ;;
            0) return 0 ;;
        esac
    fi
    case "$action" in
        start|restart|stop|status|enable|disable) service_action "$action" ;;
        log) if [ "$init" = systemd ]; then journalctl -u frps -n 60 -f; else tail -n 60 -f "$base/frps.log"; fi ;;
        info) cat "$cfg" ;;
        verify) "$base/frps" verify -c "$cfg" ;;
        *) die "未知命令，执行 frp 打开菜单" ;;
    esac
}
main "$@"
