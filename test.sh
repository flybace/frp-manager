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
if [ "$#" -gt 0 ]; then "$1" verify -c "$tmp/test.toml"; fi
echo PASS
