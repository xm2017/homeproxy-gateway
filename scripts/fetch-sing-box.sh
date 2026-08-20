#!/usr/bin/env sh
set -eu

VERSION="${SING_BOX_VERSION:-1.13.14}"
ARCH="${SING_BOX_ARCH:-openwrt_x86_64}"
OUT_DIR="${OUT_DIR:-$(pwd)/dl}"
case "$ARCH" in
	openwrt_*)
		ASSET="sing-box_${VERSION}_${ARCH}.ipk"
		;;
	*)
		ASSET="sing-box-${VERSION}-linux-${ARCH}.tar.gz"
		;;
esac
URL="https://github.com/SagerNet/sing-box/releases/download/v${VERSION}/${ASSET}"

mkdir -p "$OUT_DIR"
tmp="${OUT_DIR}/${ASSET}"

if [ ! -s "$tmp" ]; then
	curl -fL --retry 3 --retry-delay 2 -C - -o "$tmp" "$URL"
else
	curl -fL --retry 3 --retry-delay 2 -C - -o "$tmp" "$URL" || true
fi
case "$ARCH" in
	openwrt_*)
		extract_dir="$OUT_DIR/sing-box-${VERSION}-${ARCH}"
		rm -rf "$extract_dir"
		mkdir -p "$extract_dir/control" "$extract_dir/data"
		if tar -tzf "$tmp" >/dev/null 2>&1; then
			tar -xzf "$tmp" -C "$extract_dir/control"
		else
			(cd "$extract_dir/control" && ar -x "$tmp")
		fi
		if [ -f "$extract_dir/control/data.tar.gz" ]; then
			tar -xzf "$extract_dir/control/data.tar.gz" -C "$extract_dir/data"
		elif [ -f "$extract_dir/control/data.tar.zst" ]; then
			tar --zstd -xf "$extract_dir/control/data.tar.zst" -C "$extract_dir/data"
		else
			echo "Unsupported OpenWrt ipk payload: $tmp" >&2
			exit 2
		fi
		cp -f "$extract_dir/data/usr/bin/sing-box" "$OUT_DIR/sing-box"
		rm -f "$OUT_DIR/libcronet.so"
		;;
	*)
		tar -xzf "$tmp" -C "$OUT_DIR"
		cp -f "$OUT_DIR/sing-box-${VERSION}-linux-${ARCH}/sing-box" "$OUT_DIR/sing-box"
		if [ -f "$OUT_DIR/sing-box-${VERSION}-linux-${ARCH}/libcronet.so" ]; then
			cp -f "$OUT_DIR/sing-box-${VERSION}-linux-${ARCH}/libcronet.so" "$OUT_DIR/libcronet.so"
			chmod 0644 "$OUT_DIR/libcronet.so"
		fi
		;;
esac
chmod 0755 "$OUT_DIR/sing-box"

echo "$OUT_DIR/sing-box"
