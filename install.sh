#!/bin/sh
set -eu
umask 077
version=0.72.1
manager_version=2026.12.18.2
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
    echo "FRPS 管理器 $manager_version | 系统 ${os:-$kernel} | CPU $machine → $arch | 服务 $init | 包管理 $pkg"
    missing=
    for p in tar gzip sha256sum od tr awk flock; do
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
            0) { [ "$2" = 0 ] || [ "${3:-}" = optional ]; } && return 0 ;;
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

set_endpoint() {
    suggested=${SSH_CONNECTION:-}
    set -- $suggested
    suggested=${3:-}
    ask "供 FRPC 使用的服务器公网 IP 或域名（请核对）" "$suggested"
    case "$answer" in
        ''|-*|*[!a-zA-Z0-9.:-]*) die "请输入有效的服务器 IP 或域名" ;;
    esac
    printf '%s\n' "$answer" > "$base/endpoint"
}

config_value() {
    awk -v key="$1" '
        { i = index($0, "="); if (!i) next
          lhs = substr($0, 1, i - 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", lhs)
          if (lhs == key) { out = substr($0, i + 1); sub(/^[[:space:]]+/, "", out); print out; exit } }
    ' "$cfg"
}

read_endpoint() {
    if [ -s "$base/endpoint" ]; then
        IFS= read -r configured_endpoint < "$base/endpoint" || :
        printf '%s' "$configured_endpoint"
    fi
}

panel_access() {
    dashboard=$(config_value webServer.port)
    [ "${dashboard:-0}" != 0 ] || { echo "网页面板       已关闭"; return; }
    case "$(config_value webServer.addr)" in
        '"0.0.0.0"')
            host=$(read_endpoint)
            printf '公网 IPv4 面板  http://%s:%s\n' "${host:-<服务器公网IPv4或域名>}" "$dashboard"
            printf '从公网访问须放行 TCP %s（建议仅允许自己的来源 IP）\n' "$dashboard"
            ;;
        ''|'"127.0.0.1"')
            host=$(read_endpoint)
            printf '服务器本机面板  http://127.0.0.1:%s\n' "$dashboard"
            printf '在自己的电脑运行 ssh -N -L %s:127.0.0.1:%s %s@%s\n' "$dashboard" "$dashboard" "${SUDO_USER:-root}" "${host:-<服务器公网IP或域名>}"
            printf '建立转发后，在自己的浏览器打开 http://127.0.0.1:%s\n' "$dashboard"
            ;;
        *) printf '网页面板监听    %s:%s\n' "$(config_value webServer.addr)" "$dashboard" ;;
    esac
}

show_connection() {
    host=$(read_endpoint)
    host=${host:-<服务器公网IP或域名>}
    authority=$host
    case "$host" in *:*) authority="[$host]" ;; esac
    p=$(config_value bindPort)
    auth=$(config_value auth.token)
    printf '\nFRPC 连接地址  %s:%s\n' "$authority" "${p:-7000}"
    if [ "${1:-}" != summary ]; then
        printf '客户端 Token   %s\n' "${auth:-未找到（检查 frps.toml）}"
    fi
    hp=$(config_value vhostHTTPPort)
    sp=$(config_value vhostHTTPSPort)
    [ "${hp:-0}" = 0 ] || printf 'HTTP 反代入口   http://%s:%s（按 FRPC 配置的域名访问）\n' "$authority" "$hp"
    [ "${sp:-0}" = 0 ] || printf 'HTTPS 反代入口  https://%s:%s（按 FRPC 配置的域名访问）\n' "$authority" "$sp"
    dashboard=$(config_value webServer.port)
    panel_access
    [ "${1:-}" != summary ] || return 0
    if [ "${dashboard:-0}" != 0 ]; then
        printf '面板用户名     %s\n面板密码       %s\n' "$(config_value webServer.user)" "$(config_value webServer.password)"
    fi
    printf '配置文件       %s\n管理命令       frp\n' "$cfg"
}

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
    port "本机面板端口，0 关闭" 7500 optional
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
        systemctl "$1" frps.service --no-pager 9>&-
    else
        case "$1" in
            enable) rc-update add frps default 9>&- ;;
            disable) rc-update del frps default 9>&- ;;
            *) rc-service frps "$1" 9>&- ;;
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
exists() { [ -e "$1" ] || [ -L "$1" ]; }
managed() {
    [ -f "$cfg" ] && [ ! -L "$base" ] && [ ! -L "$cfg" ] &&
        [ -x "$base/frps" ] && [ ! -L "$base/frps" ] &&
        [ -f "$unit" ] && [ ! -L "$unit" ] &&
        [ -f "$cli" ] && [ ! -L "$cli" ] &&
        grep -Fqx 'base=/opt/frps-manager' "$cli" &&
        if [ "$init" = systemd ]; then
            grep -Fqx "ExecStart=$base/frps -c $cfg" "$unit" &&
                [ "$(systemctl show -p FragmentPath --value frps.service)" = "$unit" ]
        else
            grep -Fqx "command=$base/frps" "$unit"
        fi
}

detect() {
    detected=fresh
    if managed; then detected=managed; return; fi
    for file in "$base" "$cli" "$unit" /etc/init.d/frps /etc/frp/frps.toml /etc/frp/frps.ini \
        /usr/lib/systemd/system/frps.service /lib/systemd/system/frps.service; do
        if exists "$file"; then detected=external; return; fi
    done
    if has frp || has frps ||
        { has pgrep && pgrep -x frps >/dev/null 2>&1; } ||
        { [ "$init" = systemd ] && [ "$(systemctl show -p LoadState --value frps.service 2>/dev/null || :)" = loaded ]; } ||
        { has docker && docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | grep -Ei '(^|[ /_-])frps?([:/ _-]|$)' >/dev/null; }; then
        detected=external
    fi
}

download_binary() {
    dir=frp_${version}_linux_$arch
    url=https://github.com/fatedier/frp/releases/download/v$version/$dir.tar.gz
    archive=$1/core.tar.gz
    echo "下载官方 FRPS $version ($arch)"
    if has curl; then
        curl -fL --retry 2 --connect-timeout 15 "$url" -o "$archive" || return 1
    else
        wget -O "$archive" "$url" || return 1
    fi
    printf '%s  %s\n' "$digest" "$archive" | sha256sum -c - || return 1
    tar -xzf "$archive" -C "$1" "$dir/frps" || return 1
    mv "$1/$dir/frps" "$1/frps.new" || return 1
    rmdir "$1/$dir" || return 1
    rm "$archive" || return 1
    chmod 700 "$1/frps.new"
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
    detect
    [ "$detected" = fresh ] || die "检测到已有 FRP 安装，请运行管理菜单检查状态"
    (umask 022; mkdir -p /opt /usr/local/bin)
    registered=no
    copied=no
    mkdir "$base"
    trap rollback EXIT
    set_endpoint
    configure "$cfg"
    ask "开机自启？(y/n)" y
    auto=$answer
    download_binary "$base" || die "官方安装包下载或校验失败"
    mv "$base/frps.new" "$base/frps"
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
    show_connection
}

update_manager() (
    [ -f "$0" ] || die "请先下载 install.sh 再执行"
    if cmp -s "$0" "$cli"; then
        printf '当前管理命令已是 %s\n' "$manager_version"
        return
    fi

    previous=$(mktemp "$base/frp.before-update.XXXXXXXX")
    cp "$cli" "$previous" || die "备份旧管理命令失败：$previous"
    staged=$(mktemp "$cli.new.XXXXXXXX")
    trap 'rm -f "$staged"' EXIT
    cp "$0" "$staged"
    chmod 755 "$staged"
    sh -n "$staged" || die "新版脚本语法校验失败"
    cmp -s "$0" "$staged" || die "新版脚本内容校验失败"
    mv -f "$staged" "$cli"
    cmp -s "$0" "$cli" || die "管理命令校验失败，旧版备份：$previous"
    printf '已更新 %s 至 %s，旧版备份：%s\n' "$cli" "$manager_version" "$previous"
    resolved=$(command -v frp || :)
    if [ "$resolved" != "$cli" ]; then
        printf '当前 PATH 中 frp 指向 %s，请直接执行 %s 并核对 PATH\n' "${resolved:-未找到}" "$cli" >&2
    fi
)

reinstall_server() {
    [ -z "$missing" ] || die "缺少工具：$missing"
    [ -f "$0" ] || die "请先下载 install.sh 再执行"
    [ "$detected" = managed ] || die "当前不是本工具完整受管安装，检测结果：$detected。配置和文件已保留，请先执行 frp status 核对"
    for required in "$base/frps" "$cfg" "$cli" "$unit"; do
        [ -f "$required" ] || die "升级前检查失败，缺少文件：$required。未修改任何文件"
    done
    ask "短暂停机并重装，保留配置、端口和 Token？输入 yes 确认" n
    [ "$answer" = yes ] || return 0
    saved_dir=$(mktemp -d "$base.reinstall.XXXXXXXX")
    echo "已确认升级，备份目录：$saved_dir"
    cp -p "$base/frps" "$saved_dir/frps.previous" || die "备份 FRPS 二进制失败：$base/frps"
    cp -p "$cli" "$saved_dir/frp.previous" || die "备份管理命令失败：$cli"
    cp -p "$cfg" "$saved_dir/frps.toml" || die "备份配置失败：$cfg"
    cp -p "$0" "$saved_dir/frp.new" || die "备份新管理器失败：$0"
    chmod 755 "$saved_dir/frp.new"
    echo "正在下载并校验 FRPS $version"
    download_binary "$saved_dir" || die "下载失败，当前服务未改动。备份：$saved_dir"
    "$saved_dir/frps.new" verify -c "$cfg" || die "新版无法读取现有配置。备份：$saved_dir"
    sh -n "$saved_dir/frp.new" && cmp -s "$0" "$saved_dir/frp.new" ||
        die "新管理器校验失败，当前服务未改动。备份：$saved_dir"
    was_running=no
    if running; then
        was_running=yes
        service_action stop || die "旧服务停止失败，已取消重装"
    fi
    echo "正在替换 FRPS 和管理入口"
    if ! mv -f "$saved_dir/frps.new" "$base/frps" ||
        ! install -m 755 "$saved_dir/frp.new" "$cli" ||
        { [ "$was_running" = yes ] && { ! service_action start || ! sleep 2 || ! running; }; }; then
        if [ "$was_running" = yes ]; then service_action stop || die "新版未能停止，请保留备份并检查：$saved_dir"; fi
        cp -p "$saved_dir/frps.previous" "$base/frps"
        cp -p "$saved_dir/frp.previous" "$cli"
        if [ "$was_running" = yes ]; then service_action start; fi
        die "重装失败，已恢复旧文件。备份：$saved_dir"
    fi
    cmp -s "$saved_dir/frp.new" "$cli" || {
        if [ "$was_running" = yes ]; then service_action stop || :; fi
        cp -p "$saved_dir/frps.previous" "$base/frps"
        cp -p "$saved_dir/frp.previous" "$cli"
        if [ "$was_running" = yes ]; then service_action start || :; fi
        die "新管理器入口校验失败，已恢复旧文件。备份：$saved_dir"
    }
    printf '重装完成，旧文件备份在 %s\n' "$saved_dir"
    show_connection
}

uninstall_server() {
    ask "停止并卸载本工具管理的 FRPS，归档配置和 Token？输入 yes 确认" n
    [ "$answer" = yes ] || return 0
    saved_dir=$(mktemp -d "$base.uninstalled.XXXXXXXX")
    cp -a "$base" "$saved_dir/data"
    cp -p "$cli" "$unit" "$saved_dir/"
    cmp "$cfg" "$saved_dir/data/frps.toml" || die "备份校验失败"
    if running; then service_action stop || die "停止失败，已保留原安装"; fi
    if [ "$init" = systemd ]; then
        if systemctl is-enabled --quiet frps.service; then service_action disable || die "关闭自启失败，已保留原安装"; fi
    elif [ -L /etc/runlevels/default/frps ]; then
        service_action disable || die "关闭自启失败，已保留原安装"
    fi
    mv "$base" "$saved_dir/original"
    rm -f "$unit" "$cli"
    if [ "$init" = systemd ]; then systemctl daemon-reload; fi
    printf '已卸载。配置和凭据备份在 %s\n' "$saved_dir"
}

panel_status() {
    dashboard=$(config_value webServer.port)
    if [ "${dashboard:-0}" = 0 ]; then
        echo "网页面板：关闭"
        return
    fi
    panel_access
    if ! running; then
        echo "FRPS 未运行，请先启动服务"
    elif has curl; then
        code=$(curl -s -o /dev/null -w '%{http_code}' --noproxy '*' --max-time 3 "http://127.0.0.1:$dashboard/" || :)
        case "$code" in
            200|301|302|401|403) echo "面板已响应（HTTP $code）" ;;
            *) echo "面板未正常响应，请查看服务日志" ;;
        esac
    fi
}

configure_https() (
    old_port=$(config_value vhostHTTPSPort)
    ask "FRPS HTTPS 透传端口（客户端 type=https 对应，输入 0 关闭）" "${old_port:-443}"
    port=$answer
    case "$port" in ''|*[!0-9]*|0[0-9]*) die "请输入非负整数端口" ;; esac
    [ "$port" -le 65535 ] || die "端口必须在 0 到 65535 之间"
    candidate=$(mktemp "$base/.frps-https.XXXXXXXX")
    backup=$(mktemp "$base/frps.toml.before-https.XXXXXXXX")
    trap 'rm -f "$candidate" "$backup"' EXIT
    awk '!/^[[:space:]]*vhostHTTPSPort[[:space:]]*=/' "$cfg" > "$candidate"
    printf 'vhostHTTPSPort = %s\n' "$port" >> "$candidate"
    "$base/frps" verify -c "$candidate" || die "HTTPS 配置校验失败，现有配置已保留"
    cp -p "$cfg" "$backup"
    was_running=no
    if running; then was_running=yes; service_action stop; fi
    mv -f "$candidate" "$cfg"
    if [ "$was_running" = yes ] && { ! service_action start || ! sleep 2 || ! running; }; then
        cp -p "$backup" "$cfg"
        service_action start || :
        die "HTTPS 配置启动失败，已恢复原配置。备份：$backup"
    fi
    echo "vhostHTTPSPort 已设置为 $port"
    echo "配置文件：$cfg"
    echo "配置备份：$backup"
    show_connection
)
configure_panel() (
    mode=$1
    old_port=$(config_value webServer.port)
    case "$mode:${old_port:-0}" in
        on:0|off:[1-9]*|public:[1-9]*|local:[1-9]*) ;;
        public:0|local:0) die "请先启用网页面板" ;;
        on:*) echo "网页面板已配置"; panel_status; return ;;
        off:0) echo "网页面板已经关闭"; return ;;
    esac
    if awk '/^[[:space:]]*\[\[?[[:space:]]*["\047]?webServer(["\047]|[[:space:].\]])/ ||
            /^[[:space:]]*webServer[[:space:]]*=/ { found=1 } END { exit !found }' "$cfg"; then
        die "当前配置使用了独立的 webServer 表，请手动编辑 $cfg 后验证，文件已保留"
    fi
    candidate=$(mktemp "$base/.frps-panel.XXXXXXXX")
    trap 'rm -f "$candidate"' EXIT
    if [ "$mode" = on ]; then
        used="$(config_value bindPort) $(config_value vhostHTTPPort) $(config_value vhostHTTPSPort)"
        port "本机面板端口" 7500
        panel=$answer
        [ "$panel" != 0 ] || return 0
        ask "面板用户名" admin
        user=$answer
        secret "面板密码"
        password=$answer
        printf 'webServer.addr = "127.0.0.1"\nwebServer.port = %s\n' "$panel" >> "$candidate"
        printf 'webServer.user = "%s"\nwebServer.password = "%s"\n' "$(quote "$user")" "$(quote "$password")" >> "$candidate"
        awk '!/^[[:space:]]*webServer[[:space:]]*\./' "$cfg" >> "$candidate"
    elif [ "$mode" = off ]; then
        ask "关闭网页面板？输入 yes 确认" n
        [ "$answer" = yes ] || return 0
        awk '!/^[[:space:]]*webServer[[:space:]]*\./' "$cfg" >> "$candidate"
    else
        addr=127.0.0.1
        if [ "$mode" = public ]; then
            host=$(read_endpoint)
            case "$host" in ''|*:*) die "请先在菜单 8 设置公网 IPv4 或域名" ;; esac
            for key in webServer.user webServer.password; do
                case "$(config_value "$key")" in ''|'""'|"''") die "公网访问需要已设置面板用户名和密码" ;; esac
            done
            addr=0.0.0.0
        fi
        if [ "$(config_value webServer.addr)" = "\"$addr\"" ]; then
            panel_status
            return
        fi
        if [ "$mode" = public ]; then
            ask "公网模式使用明文 HTTP，请先限制防火墙来源 IP，输入 yes 确认" n
            [ "$answer" = yes ] || return 0
        fi
        printf 'webServer.addr = "%s"\n' "$addr" >> "$candidate"
        awk '!/^[[:space:]]*webServer[[:space:]]*\.[[:space:]]*addr[[:space:]]*=/' "$cfg" >> "$candidate"
    fi
    "$base/frps" verify -c "$candidate" || die "新面板配置校验失败，现有配置已保留"
    backup=$(mktemp "$base/frps.toml.before-panel.XXXXXXXX")
    cp -p "$cfg" "$backup"
    was_running=no
    if running; then
        ask "应用面板设置将短暂重启 FRPS，输入 yes 确认" n
        [ "$answer" = yes ] || return 0
        was_running=yes
    fi
    mv -f "$candidate" "$cfg"
    if [ "$was_running" = yes ] && { ! service_action restart || ! sleep 2 || ! running; }; then
        cp -p "$backup" "$candidate"
        mv -f "$candidate" "$cfg"
        if service_action restart && sleep 2 && running; then
            die "面板配置启动失败，已恢复原配置和服务"
        fi
        die "已恢复原配置，服务未恢复，请查看日志"
    fi
    panel_status
    printf '原配置备份：%s\n' "$backup"
)

run_action() (
    action=$1
    case "$action" in
        install|update-manager|reinstall|uninstall|endpoint|https|panel-on|panel-off|panel-public|panel-local)
            has flock || die "需要 flock（util-linux）"
            exec 9>/run/frps-manager.lock
            flock -n 9 || die "已有 FRPS 管理任务进行中"
            detect
            if [ "$action" = install ]; then
                [ "$detected" = fresh ] || die "检测到已有 FRP，已取消安装"
            else
                [ "$detected" = managed ] || die "受管安装状态已变化，已取消"
            fi ;;
    esac
    case "$action" in
        install) install_server ;;
        update-manager) update_manager ;;
        reinstall) reinstall_server ;;
        uninstall) uninstall_server ;;
        endpoint) set_endpoint; show_connection ;;
        panel-on) configure_panel on ;;
        panel-off) configure_panel off ;;
        panel-public) configure_panel public ;;
        panel-local) configure_panel local ;;
        https) configure_https ;;
        panel) panel_status ;;
        start|restart|stop|status|enable|disable) service_action "$action" ;;
        log) if [ "$init" = systemd ]; then journalctl -u frps -n 60 --no-pager; else tail -n 60 "$base/frps.log"; fi ;;
        info) show_connection ;;
        version) printf 'FRPS 管理器 %s\nFRPS %s\n' "$manager_version" "$version" ;;
        verify) "$base/frps" verify -c "$cfg" ;;
        *) die "未知命令，执行 frp 打开菜单" ;;
    esac
)

menu() {
    while :; do
        detect
        case "$detected" in
            fresh)
                printf '\nFRPS 管理 · 尚未安装\n  1. 安装 FRPS\n  0. 退出\n'
                printf '请选择 [0] ' >&2
                IFS= read -r answer || return 0
                case "${answer:-0}" in 1) action=install ;; 0) return 0 ;; *) echo "无效选项"; continue ;; esac
                ;;
            external)
                echo "检测到其他来源的 FRP 或不完整的旧安装，请先核对原服务、进程和目录"
                return 1 ;;
            managed)
                if running; then state=运行中; else state=已停止; fi
                dashboard=$(config_value webServer.port)
                if [ "${dashboard:-0}" = 0 ]; then
                    panel_label=关闭
                elif [ "$(config_value webServer.addr)" = '"0.0.0.0"' ]; then
                    panel_label="公网 IPv4 端口 $dashboard"
                else
                    panel_label="监听端口 $dashboard"
                fi
                printf '\nFRPS 管理 · %s · 网页面板 %s\n' "$state" "$panel_label"
                show_connection summary
                printf '%s\n' '  1. 服务状态       2. 启动              3. 停止' \
                    '  4. 重启           5. 最近日志          6. 验证配置' \
                    '  7. 查看连接信息   8. 设置公网地址      9. 检查网页面板' \
                    ' 10. 启用网页面板  11. 关闭网页面板     12. 设置开机自启' \
                    ' 13. 取消开机自启  14. 保留配置重装     15. 备份并卸载' \
                    ' 16. 切换公网访问  17. 切回本机监听     18. 设置 HTTPS 入口' '  0. 退出'
                printf '请选择 [0] ' >&2
                IFS= read -r answer || return 0
                case "${answer:-0}" in
                    1) action=status ;; 2) action=start ;; 3) action=stop ;;
                    4) action=restart ;; 5) action=log ;; 6) action=verify ;;
                    7) action=info ;; 8) action=endpoint ;; 9) action=panel ;;
                    10) action=panel-on ;; 11) action=panel-off ;; 12) action=enable ;;
                    13) action=disable ;; 14) action=reinstall ;; 15) action=uninstall ;;
                    16) action=panel-public ;; 17) action=panel-local ;; 18) action=https ;;
                    0) return 0 ;; *) echo "无效选项"; continue ;;
                esac ;;
        esac
        set +e
        run_action_strict "$action"
        result=$?
        set -e
        if [ "$result" -ne 0 ]; then printf '操作结束，退出码 %s\n' "$result" >&2; fi
    done
}

run_action_strict() (
    set -e
    run_action "$1"
)

main() {
    probe
    action=${1:-}
    [ "$action" != probe ] || return 0
    [ "$kernel" = Linux ] && [ "$arch" != unsupported ] || die "暂不支持此系统或架构"
    [ "$init" != unknown ] || die "需要运行中的 systemd 或 OpenRC"
    [ "$(id -u)" = 0 ] || die "请使用 root 或 sudo 执行"
    detect
    if [ "$detected" = external ]; then
        die "检测到其他来源的 FRP 或不完整的旧安装。请先核对原服务、进程和目录，当前资料已保留"
    fi
    if [ "$detected" = fresh ]; then
        case "$action" in ''|install) action=install ;; menu) ;; *) die "未检测到本工具管理的 FRPS" ;; esac
    elif [ "$action" = install ] || { [ -z "$action" ] && [ "$0" != "$cli" ]; }; then
        if cmp -s "$0" "$cli"; then action=menu; else action=update-manager; fi
    fi
    case "$action" in ''|menu) menu ;; *) run_action "$action" ;; esac
}
main "$@"
