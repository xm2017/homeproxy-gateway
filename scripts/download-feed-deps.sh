#!/usr/bin/env sh
set -eu

BASE_URL="${BASE_URL:-https://dl.openwrt.ai/releases/25.12/packages/x86_64}"
OUT_DIR="${OUT_DIR:-$(pwd)/output/offline-feed-deps}"
PACKAGES="${PACKAGES:-ca-bundle firewall4 jsonfilter wget-ssl ucode-mod-digest}"
FEEDS="${FEEDS:-base luci packages routing}"

mkdir -p "$OUT_DIR/index" "$OUT_DIR/packages"

for feed in $FEEDS; do
	url="$BASE_URL/$feed/Packages"
	if curl -fsSL --connect-timeout 10 --max-time 60 "$url" -o "$OUT_DIR/index/$feed.Packages"; then
		echo "Indexed $feed"
	fi
done

find_pkg() {
	pkg="$1"
	for index in "$OUT_DIR"/index/*.Packages; do
		feed="${index##*/}"
		feed="${feed%.Packages}"
		file="$(awk -v pkg="$pkg" '
		BEGIN { RS=""; FS="\n" }
		$0 ~ "(^|\\n)Package: " pkg "($|\\n)" {
			for (i = 1; i <= NF; i++) {
				if ($i ~ /^Filename: /) {
					sub(/^Filename: /, "", $i);
					print $i;
					exit;
				}
			}
		}
		' "$index")"
		if [ -n "$file" ]; then
			echo "$feed/$file"
			return 0
		fi
	done
}

for pkg in $PACKAGES; do
	filename="$(find_pkg "$pkg" || true)"
	if [ -z "$filename" ]; then
		echo "Missing in feed index: $pkg" >&2
		continue
	fi
	url="$BASE_URL/${filename#./}"
	echo "Downloading $pkg from $url"
	curl -fL --retry 3 -o "$OUT_DIR/packages/${filename##*/}" "$url"
done

find "$OUT_DIR/packages" -type f -name '*.ipk' -print
