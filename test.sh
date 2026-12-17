#!/bin/sh
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed '/^main "/,$d' install.sh > "$tmp/functions"
. "$tmp/functions"
platform aarch64
[ "$arch" = arm64 ]
platform i686
[ "$arch" = unsupported ]
used=
port "面板端口" 7500 optional <<'INPUT'
0
INPUT
[ "$answer" = 0 ]
configure "$tmp/test.toml" <<'INPUT'
99999
17181
test"\abc
17181
18080
18443
17500
demo

INPUT
grep -Fx 'auth.token = "test\"\\abc"' "$tmp/test.toml"
grep -Fx 'vhostHTTPPort = 18080' "$tmp/test.toml"
grep -Eq '^webServer.password = "[0-9a-f]{48}"$' "$tmp/test.toml"
cfg=$tmp/test.toml
base=$tmp
printf '%s\n' frps.example.test > "$base/endpoint"
show_connection > "$tmp/info"
grep -Fq 'frps.example.test:17181' "$tmp/info"
grep -Fq '客户端 Token' "$tmp/info"
grep -Fq 'http://127.0.0.1:17500' "$tmp/info"
grep -Fq '面板密码' "$tmp/info"
if [ "$#" -gt 0 ]; then "$1" verify -c "$tmp/test.toml"; fi
echo PASS
