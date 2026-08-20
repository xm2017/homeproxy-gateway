#!/usr/bin/env sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
SDK_DIR="${SDK_DIR:-}"
SING_BOX_BINARY="${SING_BOX_BINARY:-$ROOT_DIR/output/dl/sing-box}"

if [ -z "$SDK_DIR" ] || [ ! -d "$SDK_DIR" ]; then
	echo "SDK_DIR must point to the Kwrt/OpenWrt 25.12 x86_64 SDK" >&2
	exit 2
fi

if [ ! -x "$SING_BOX_BINARY" ]; then
	echo "Missing sing-box binary: $SING_BOX_BINARY" >&2
	echo "Run: openwrt-plugin/scripts/fetch-sing-box.sh" >&2
	exit 2
fi

mkdir -p "$SDK_DIR/package/homeproxy-gateway-local"
rm -rf "$SDK_DIR/package/homeproxy-gateway-local/luci-app-homeproxy-gateway" \
       "$SDK_DIR/package/homeproxy-gateway-local/sing-box-homeproxy-gateway"
cp -a "$ROOT_DIR/openwrt-plugin/luci-app-homeproxy-gateway" "$SDK_DIR/package/homeproxy-gateway-local/"
cp -a "$ROOT_DIR/openwrt-plugin/sing-box-homeproxy-gateway" "$SDK_DIR/package/homeproxy-gateway-local/"

(
	cd "$SDK_DIR"
	make defconfig
	make package/sing-box-homeproxy-gateway/compile V=s SING_BOX_BINARY="$SING_BOX_BINARY"
	make package/luci-app-homeproxy-gateway/compile V=s
)

find "$SDK_DIR/bin/packages" "$SDK_DIR/bin/targets" -type f \
	\( -name 'luci-app-homeproxy-gateway_*.ipk' -o -name 'sing-box-homeproxy-gateway_*.ipk' -o -name 'luci-i18n-homeproxy-gateway-zh-cn_*.ipk' \) \
	-print
