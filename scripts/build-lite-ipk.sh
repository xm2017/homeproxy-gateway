#!/usr/bin/env sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/output/lite-ipk}"
VERSION="${PKG_VERSION:-1.0.81}"
RELEASE="${PKG_RELEASE:-1}"

rm -rf "$OUT_DIR/build"
mkdir -p "$OUT_DIR/build/homeproxy-gateway-lite/control" "$OUT_DIR/build/homeproxy-gateway-lite/data"

work="$OUT_DIR/build/homeproxy-gateway-lite"
data="$work/data"

cp -a "$ROOT_DIR/openwrt-plugin/luci-app-homeproxy-gateway/root/." "$data/"
mkdir -p "$data/www"
cp -a "$ROOT_DIR/openwrt-plugin/luci-app-homeproxy-gateway/htdocs/." "$data/www/"
mkdir -p "$data/usr/lib/lua/luci/i18n" "$data/etc/uci-defaults"
"$ROOT_DIR/openwrt-plugin/scripts/compile-luci-i18n.py" \
	"$ROOT_DIR/openwrt-plugin/luci-app-homeproxy-gateway/po/zh_Hans/homeproxy.po" \
	"$data/usr/lib/lua/luci/i18n/homeproxy.zh-cn.lmo"
cp -f "$data/usr/lib/lua/luci/i18n/homeproxy.zh-cn.lmo" \
	"$data/usr/lib/lua/luci/i18n/homeproxy-gateway.zh-cn.lmo"
cp -f "$data/usr/lib/lua/luci/i18n/homeproxy.zh-cn.lmo" \
	"$data/usr/lib/lua/luci/i18n/homeproxy.en.lmo"
cp -f "$data/usr/lib/lua/luci/i18n/homeproxy.zh-cn.lmo" \
	"$data/usr/lib/lua/luci/i18n/homeproxy-gateway.en.lmo"
cat > "$data/etc/uci-defaults/luci-i18n-homeproxy-gateway-zh-cn" <<'EOF'
#!/bin/sh
uci set luci.languages.zh_cn='简体中文'
uci commit luci
exit 0
EOF
chmod 0755 "$data/etc/uci-defaults/luci-i18n-homeproxy-gateway-zh-cn"

cat > "$work/control/control" <<EOF
Package: homeproxy-gateway
Version: $VERSION-$RELEASE
Architecture: all
Maintainer: HomeProxy Gateway
Section: net
Priority: optional
Depends: sing-box-homeproxy-gateway, firewall4, kmod-nft-tproxy, ucode-mod-digest, curl, jsonfilter, wget-ssl, ca-bundle
Description: HomeProxy Gateway LuCI app for Kwrt 25.12. Uses private sing-box.
EOF

cat > "$work/control/conffiles" <<'EOF'
/etc/config/homeproxy_gateway
/etc/homeproxy-gateway/resources/direct_list.txt
/etc/homeproxy-gateway/resources/proxy_list.txt
EOF

cat > "$work/control/postinst" <<'EOF'
#!/bin/sh
[ -x /etc/uci-defaults/luci-homeproxy-gateway ] && /etc/uci-defaults/luci-homeproxy-gateway || true
[ -x /etc/uci-defaults/luci-homeproxy-gateway-migration ] && /etc/uci-defaults/luci-homeproxy-gateway-migration || true
[ -x /etc/homeproxy-gateway/scripts/apply_gateway_fixes.sh ] && /etc/homeproxy-gateway/scripts/apply_gateway_fixes.sh || true
[ -x /etc/init.d/homeproxy-gateway ] && /etc/init.d/homeproxy-gateway enable || true
/etc/init.d/rpcd restart >/dev/null 2>&1 || true
/etc/init.d/uhttpd restart >/dev/null 2>&1 || true
exit 0
EOF
chmod 0755 "$work/control/postinst"

echo "2.0" > "$work/debian-binary"
(cd "$work/control" && COPYFILE_DISABLE=1 tar --format ustar --owner=0 --group=0 -czf "$work/control.tar.gz" .)
(cd "$work/data" && COPYFILE_DISABLE=1 tar --format ustar --owner=0 --group=0 -czf "$work/data.tar.gz" .)
(
	cd "$work"
	COPYFILE_DISABLE=1 tar --format ustar --owner=0 --group=0 -czf "$OUT_DIR/homeproxy-gateway_${VERSION}-${RELEASE}_all.ipk" \
		./debian-binary ./data.tar.gz ./control.tar.gz
)

rm -rf "$OUT_DIR/build"
echo "$OUT_DIR/homeproxy-gateway_${VERSION}-${RELEASE}_all.ipk"
