#!/usr/bin/env sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
SDK_DIR="${SDK_DIR:-}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/output/kwrt-25.12.0-rc2-x86_64}"

if [ -z "$SDK_DIR" ] || [ ! -d "$SDK_DIR" ]; then
	echo "SDK_DIR must point to the Kwrt/OpenWrt 25.12 x86_64 SDK" >&2
	exit 2
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/packages"

find "$SDK_DIR/bin/packages" "$SDK_DIR/bin/targets" -type f -name '*.ipk' \
	\( -name 'luci-app-homeproxy-gateway_*.ipk' \
	-o -name 'sing-box-homeproxy-gateway_*.ipk' \
	-o -name 'luci-i18n-homeproxy-gateway-zh-cn_*.ipk' \
	-o -name 'firewall4_*.ipk' \
	-o -name 'kmod-nft-tproxy_*.ipk' \
	-o -name 'ucode-mod-digest_*.ipk' \
	-o -name 'ca-bundle_*.ipk' \
	-o -name 'jsonfilter_*.ipk' \
	-o -name 'wget-ssl_*.ipk' \) \
	-exec cp -f {} "$OUT_DIR/packages/" \;

cat > "$OUT_DIR/install.sh" <<'EOF'
#!/bin/sh
set -eu

cd "$(dirname "$0")"
opkg install ./packages/*.ipk

mkdir -p /etc/homeproxy-gateway/resources
if [ -d /usr/share/homeproxy-gateway/default-resources ]; then
	for file in /usr/share/homeproxy-gateway/default-resources/*; do
		[ -f "$file" ] || continue
		target="/etc/homeproxy-gateway/resources/${file##*/}"
		[ -e "$target" ] || cp -f "$file" "$target"
	done
fi

/etc/init.d/rpcd restart || true
/etc/init.d/uhttpd restart || true

echo "Installed HomeProxy Gateway. LuCI path: Services -> HomeProxy Gateway"
echo "Service is installed as /etc/init.d/homeproxy-gateway"
EOF
chmod 0755 "$OUT_DIR/install.sh"

(
	cd "$OUT_DIR"
	sha256sum install.sh packages/*.ipk > sha256sums.txt
)

echo "$OUT_DIR"
