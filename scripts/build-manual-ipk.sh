#!/usr/bin/env sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/output/manual-ipk}"
VERSION="${PKG_VERSION:-1.0.81}"
RELEASE="${PKG_RELEASE:-1}"
SING_BOX_BINARY="${SING_BOX_BINARY:-$ROOT_DIR/output/dl/sing-box}"

mkdir -p "$OUT_DIR"
rm -rf "$OUT_DIR/build"
mkdir -p "$OUT_DIR/build"

make_ipk() {
	pkg="$1"
	version="$2"
	arch="$3"
	depends="$4"
	src_root="$5"
	conffiles="${6:-}"

	work="$OUT_DIR/build/$pkg"
	rm -rf "$work"
	mkdir -p "$work/control" "$work/data"
	cp -a "$src_root/." "$work/data/"

	cat > "$work/control/control" <<EOF
Package: $pkg
Version: $version
Architecture: $arch
Maintainer: HomeProxy Gateway
Section: net
Priority: optional
Description: HomeProxy Gateway package for Kwrt 25.12
EOF
	if [ -n "$depends" ]; then
		echo "Depends: $depends" >> "$work/control/control"
	fi

	if [ -n "$conffiles" ]; then
		printf '%s\n' "$conffiles" > "$work/control/conffiles"
	fi

	if [ "$pkg" = "luci-app-homeproxy-gateway" ]; then
		cat > "$work/control/postinst" <<'EOF'
#!/bin/sh
[ -x /etc/uci-defaults/luci-homeproxy-gateway ] && /etc/uci-defaults/luci-homeproxy-gateway || true
[ -x /etc/uci-defaults/luci-homeproxy-gateway-migration ] && /etc/uci-defaults/luci-homeproxy-gateway-migration || true
[ -x /etc/homeproxy-gateway/scripts/apply_gateway_fixes.sh ] && /etc/homeproxy-gateway/scripts/apply_gateway_fixes.sh || true
/etc/init.d/rpcd restart >/dev/null 2>&1 || true
/etc/init.d/uhttpd restart >/dev/null 2>&1 || true
exit 0
EOF
		chmod 0755 "$work/control/postinst"
	fi

	echo "2.0" > "$work/debian-binary"
	(cd "$work/control" && tar --owner=0 --group=0 -czf "$work/control.tar.gz" .)
	(cd "$work/data" && tar --owner=0 --group=0 -czf "$work/data.tar.gz" .)
	(cd "$work" && ar r "$OUT_DIR/${pkg}_${version}-${RELEASE}_${arch}.ipk" debian-binary control.tar.gz data.tar.gz >/dev/null)
}

if [ ! -x "$SING_BOX_BINARY" ]; then
	echo "Missing sing-box binary: $SING_BOX_BINARY" >&2
	echo "Run: openwrt-plugin/scripts/fetch-sing-box.sh" >&2
	exit 2
fi

luci_root="$OUT_DIR/build/luci-root"
rm -rf "$luci_root"
mkdir -p "$luci_root"
cp -a "$ROOT_DIR/openwrt-plugin/luci-app-homeproxy-gateway/root/." "$luci_root/"
cp -a "$ROOT_DIR/openwrt-plugin/luci-app-homeproxy-gateway/htdocs" "$luci_root/www"
mkdir -p "$luci_root/usr/lib/lua/luci/i18n" "$luci_root/etc/uci-defaults"
"$ROOT_DIR/openwrt-plugin/scripts/compile-luci-i18n.py" \
	"$ROOT_DIR/openwrt-plugin/luci-app-homeproxy-gateway/po/zh_Hans/homeproxy.po" \
	"$luci_root/usr/lib/lua/luci/i18n/homeproxy.zh-cn.lmo"
cp -f "$luci_root/usr/lib/lua/luci/i18n/homeproxy.zh-cn.lmo" \
	"$luci_root/usr/lib/lua/luci/i18n/homeproxy-gateway.zh-cn.lmo"
cp -f "$luci_root/usr/lib/lua/luci/i18n/homeproxy.zh-cn.lmo" \
	"$luci_root/usr/lib/lua/luci/i18n/homeproxy.en.lmo"
cp -f "$luci_root/usr/lib/lua/luci/i18n/homeproxy.zh-cn.lmo" \
	"$luci_root/usr/lib/lua/luci/i18n/homeproxy-gateway.en.lmo"
cat > "$luci_root/etc/uci-defaults/luci-i18n-homeproxy-gateway-zh-cn" <<'EOF'
#!/bin/sh
uci set luci.languages.zh_cn='简体中文'
uci commit luci
exit 0
EOF
chmod 0755 "$luci_root/etc/uci-defaults/luci-i18n-homeproxy-gateway-zh-cn"

sing_root="$OUT_DIR/build/sing-root"
rm -rf "$sing_root"
mkdir -p "$sing_root/usr/libexec/homeproxy-gateway"
cp -f "$SING_BOX_BINARY" "$sing_root/usr/libexec/homeproxy-gateway/sing-box"
chmod 0755 "$sing_root/usr/libexec/homeproxy-gateway/sing-box"
if [ -f "$(dirname "$SING_BOX_BINARY")/libcronet.so" ]; then
	cp -f "$(dirname "$SING_BOX_BINARY")/libcronet.so" "$sing_root/usr/libexec/homeproxy-gateway/libcronet.so"
	chmod 0644 "$sing_root/usr/libexec/homeproxy-gateway/libcronet.so"
fi

make_ipk \
	"sing-box-homeproxy-gateway" \
	"1.13.14" \
	"x86_64" \
	"ca-bundle" \
	"$sing_root"

make_ipk \
	"luci-app-homeproxy-gateway" \
	"$VERSION" \
	"all" \
	"sing-box-homeproxy-gateway, firewall4, kmod-nft-tproxy, ucode-mod-digest, curl, jsonfilter, wget-ssl" \
	"$luci_root" \
	"/etc/config/homeproxy_gateway
/etc/homeproxy-gateway/resources/direct_list.txt
/etc/homeproxy-gateway/resources/proxy_list.txt"

rm -rf "$OUT_DIR/build"
find "$OUT_DIR" -maxdepth 1 -type f -name '*.ipk' -print
