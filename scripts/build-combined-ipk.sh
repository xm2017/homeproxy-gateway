#!/usr/bin/env sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/output/combined-ipk}"
VERSION="${PKG_VERSION:-1.0.81}"
RELEASE="${PKG_RELEASE:-1}"
SING_BOX_BINARY="${SING_BOX_BINARY:-$ROOT_DIR/output/dl/sing-box}"
APK_BIN="${APK_BIN:-apk}"
FAKEROOT_BIN="${FAKEROOT_BIN:-fakeroot}"

case "$RELEASE" in
	r*) APK_RELEASE="$RELEASE" ;;
	*) APK_RELEASE="r$RELEASE" ;;
esac
APK_VERSION="$VERSION-$APK_RELEASE"

if [ ! -x "$SING_BOX_BINARY" ]; then
	echo "Missing sing-box binary: $SING_BOX_BINARY" >&2
	echo "Run: OUT_DIR=\"$ROOT_DIR/output/dl\" openwrt-plugin/scripts/fetch-sing-box.sh" >&2
	exit 2
fi

rm -rf "$OUT_DIR/build"
mkdir -p "$OUT_DIR/build/homeproxy-gateway/apk-root/etc" "$OUT_DIR/build/homeproxy-gateway/control" "$OUT_DIR/build/homeproxy-gateway/apk" "$OUT_DIR/build/homeproxy-gateway/apk-data" "$OUT_DIR/build/homeproxy-gateway/data"

work="$OUT_DIR/build/homeproxy-gateway"
data="$work/data"
apk_root="$work/apk-root"

printf '%s\n' 'root:x:0:0:root:/root:/bin/sh' > "$apk_root/etc/passwd"
printf '%s\n' 'root:x:0:' > "$apk_root/etc/group"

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
mkdir -p "$data/usr/libexec/homeproxy-gateway"
cp -f "$SING_BOX_BINARY" "$data/usr/libexec/homeproxy-gateway/sing-box"
chmod 0755 "$data/usr/libexec/homeproxy-gateway/sing-box"
if [ -f "$(dirname "$SING_BOX_BINARY")/libcronet.so" ]; then
	cp -f "$(dirname "$SING_BOX_BINARY")/libcronet.so" "$data/usr/libexec/homeproxy-gateway/libcronet.so"
	chmod 0644 "$data/usr/libexec/homeproxy-gateway/libcronet.so"
fi

cat > "$work/control/control" <<EOF
Package: homeproxy-gateway
Version: $VERSION-$RELEASE
Architecture: x86_64
Maintainer: HomeProxy Gateway
Section: net
Priority: optional
Depends: firewall4, kmod-nft-tproxy, ucode-mod-digest, curl, jsonfilter, wget-ssl, ca-bundle
Description: HomeProxy Gateway LuCI app with bundled private sing-box for Kwrt 25.12 x86_64.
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

cat > "$work/apk/post-install" <<'EOF'
#!/bin/sh
[ "${IPKG_NO_SCRIPT}" = "1" ] && exit 0
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. "${IPKG_INSTROOT}/lib/functions.sh"
export root="${IPKG_INSTROOT}"
export pkgname="homeproxy-gateway"
add_group_and_user
default_postinst
[ -x /etc/uci-defaults/luci-homeproxy-gateway ] && /etc/uci-defaults/luci-homeproxy-gateway || true
[ -x /etc/uci-defaults/luci-homeproxy-gateway-migration ] && /etc/uci-defaults/luci-homeproxy-gateway-migration || true
[ -x /etc/homeproxy-gateway/scripts/apply_gateway_fixes.sh ] && /etc/homeproxy-gateway/scripts/apply_gateway_fixes.sh || true
[ -x /etc/init.d/homeproxy-gateway ] && /etc/init.d/homeproxy-gateway enable || true
/etc/init.d/rpcd restart >/dev/null 2>&1 || true
/etc/init.d/uhttpd restart >/dev/null 2>&1 || true
exit 0
EOF
chmod 0755 "$work/apk/post-install"

sed 's/^export root=/export PKG_UPGRADE=1\nexport root=/' "$work/apk/post-install" > "$work/apk/post-upgrade"
chmod 0755 "$work/apk/post-upgrade"

cat > "$work/apk/pre-deinstall" <<'EOF'
#!/bin/sh
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. "${IPKG_INSTROOT}/lib/functions.sh"
export root="${IPKG_INSTROOT}"
export pkgname="homeproxy-gateway"
default_prerm
EOF
chmod 0755 "$work/apk/pre-deinstall"

apk_data="$work/apk-data"
cp -a "$data/." "$apk_data/"
mkdir -p "$apk_data/lib/apk/packages"
(
	cd "$apk_data"
	find . \( -type f -o -type l \) -print | sed 's|^\\./|/|' | LC_ALL=C sort > "lib/apk/packages/homeproxy-gateway.list"
)
cp "$work/control/conffiles" "$apk_data/lib/apk/packages/homeproxy-gateway.conffiles"
while IFS= read -r conffile; do
	if [ -f "$apk_data$conffile" ]; then
		if command -v sha256sum >/dev/null 2>&1; then
			checksum="$(sha256sum "$apk_data$conffile" | awk '{print $1}')"
		else
			checksum="$(shasum -a 256 "$apk_data$conffile" | awk '{print $1}')"
		fi
		printf '%s %s\n' "$conffile" "$checksum" >> "$apk_data/lib/apk/packages/homeproxy-gateway.conffiles_static"
	fi
done < "$work/control/conffiles"

echo "2.0" > "$work/debian-binary"
(cd "$work/control" && COPYFILE_DISABLE=1 tar --format ustar --owner=0 --group=0 -czf "$work/control.tar.gz" .)
(cd "$work/data" && COPYFILE_DISABLE=1 tar --format ustar --owner=0 --group=0 -czf "$work/data.tar.gz" .)
(
	cd "$work"
	# Kwrt 25.12 feed packages are gzip-compressed tar archives containing
	# debian-binary, data.tar.gz and control.tar.gz, not ar archives.
	COPYFILE_DISABLE=1 tar --format ustar --owner=0 --group=0 -czf "$OUT_DIR/homeproxy-gateway_${VERSION}-${RELEASE}_x86_64.ipk" \
		./debian-binary ./data.tar.gz ./control.tar.gz
)

if ! command -v "$APK_BIN" >/dev/null 2>&1; then
	echo "Missing APK builder: $APK_BIN" >&2
	echo "Set APK_BIN to ImmortalWrt 25's staging_dir/host/bin/apk (or install apk-tools 3.x)." >&2
	exit 2
fi
if ! command -v "$FAKEROOT_BIN" >/dev/null 2>&1; then
	echo "Missing fakeroot: $FAKEROOT_BIN" >&2
	echo "Set FAKEROOT_BIN to the ImmortalWrt SDK fakeroot tool." >&2
	exit 2
fi

cat > "$work/apk/mkpkg.sh" <<'EOF'
#!/bin/sh
exec "$HPGW_APK_BIN" --root "$HPGW_APK_ROOT" mkpkg \
	--info "name:homeproxy-gateway" \
	--info "version:$HPGW_APK_VERSION" \
	--info "description:HomeProxy Gateway LuCI app with bundled private sing-box for ImmortalWrt 25 x86_64." \
	--info "arch:x86_64" \
	--info "license:GPL-2.0-only" \
	--info "maintainer:HomeProxy Gateway" \
	--info "depends:firewall4 kmod-nft-tproxy ucode-mod-digest curl jsonfilter wget-ssl ca-bundle" \
	--script "post-install:$HPGW_APK_SCRIPT_DIR/post-install" \
	--script "post-upgrade:$HPGW_APK_SCRIPT_DIR/post-upgrade" \
	--script "pre-deinstall:$HPGW_APK_SCRIPT_DIR/pre-deinstall" \
	--files "$HPGW_APK_FILES" \
	--output "$HPGW_APK_OUTPUT"
EOF
chmod 0755 "$work/apk/mkpkg.sh"

export HPGW_APK_BIN="$APK_BIN"
export HPGW_APK_FILES="$apk_data"
export HPGW_APK_OUTPUT="$OUT_DIR/homeproxy-gateway-${APK_VERSION}.apk"
export HPGW_APK_ROOT="$apk_root"
export HPGW_APK_SCRIPT_DIR="$work/apk"
export HPGW_APK_VERSION="$APK_VERSION"
"$FAKEROOT_BIN" -- /bin/sh "$work/apk/mkpkg.sh"

rm -rf "$OUT_DIR/build"
echo "$OUT_DIR/homeproxy-gateway_${VERSION}-${RELEASE}_x86_64.ipk"
echo "$OUT_DIR/homeproxy-gateway-${APK_VERSION}.apk"
