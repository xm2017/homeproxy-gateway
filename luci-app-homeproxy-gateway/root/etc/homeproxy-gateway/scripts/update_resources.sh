#!/bin/sh
set -eu

NAME="homeproxy-gateway"
CONF="homeproxy_gateway"

RESOURCES_DIR="/etc/$NAME/resources"
RUN_DIR="/var/run/$NAME"
TMP_DIR="$RUN_DIR/update-tmp"
LOG_PATH="$RUN_DIR/$NAME.log"

mkdir -p "$RESOURCES_DIR" "$RUN_DIR" "$TMP_DIR"

log() {
	echo -e "$(date "+%Y-%m-%d %H:%M:%S") $*" >> "$LOG_PATH"
}

to_upper() {
	echo -e "$1" | tr "[a-z]" "[A-Z]"
}

atomic_install() {
	local src="$1"
	local dest="$2"
	[ -s "$src" ] || return 1
	mv -f "$src" "$dest"
}

fetch_file() {
	local url="$1"
	local dest="$2"
	local github_token
	github_token="$(uci -q get "$CONF.config.github_token" || true)"

	if [ -n "$github_token" ]; then
		wget --timeout=20 -q --header="Authorization: Bearer $github_token" -O "$dest" "$url"
	else
		wget --timeout=20 -q -O "$dest" "$url"
	fi
}

check_list_update() {
	local listtype="$1"
	local listrepo="$2"
	local listref="$3"
	local listname="$4"
	local lock="$RUN_DIR/update_resources-$listtype.lock"
	local github_token
	local list_info
	local list_sha
	local list_ver
	local local_list_ver
	local tmp_file

	github_token="$(uci -q get "$CONF.config.github_token" || true)"
	tmp_file="$TMP_DIR/$listtype.${listname##*.}"

	exec 200>"$lock"
	if ! flock -n 200 >/dev/null 2>&1; then
		log "[$(to_upper "$listtype")] A task is already running."
		return 2
	fi

	if [ -n "$github_token" ]; then
		list_info="$(wget --timeout=20 -q --header="Authorization: Bearer $github_token" -O- "https://api.github.com/repos/$listrepo/commits?sha=$listref&path=$listname&per_page=1")"
	else
		list_info="$(wget --timeout=20 -q -O- "https://api.github.com/repos/$listrepo/commits?sha=$listref&path=$listname&per_page=1")"
	fi
	list_sha="$(echo -e "$list_info" | jsonfilter -qe "@[0].sha")"
	list_ver="$(echo -e "$list_info" | jsonfilter -qe "@[0].commit.message" | grep -Eo "[0-9-]+" | tr -d '-')"
	if [ -z "$list_sha" ] || [ -z "$list_ver" ]; then
		log "[$(to_upper "$listtype")] Failed to get latest version."
		return 1
	fi

	local_list_ver="$(cat "$RESOURCES_DIR/$listtype.ver" 2>/dev/null || echo "NOT FOUND")"
	if [ "$local_list_ver" = "$list_ver" ]; then
		log "[$(to_upper "$listtype")] Already latest: $list_ver."
		return 3
	fi

	rm -f "$tmp_file"
	if ! fetch_file "https://fastly.jsdelivr.net/gh/$listrepo@$list_sha/$listname" "$tmp_file"; then
		rm -f "$tmp_file"
		log "[$(to_upper "$listtype")] Update failed."
		return 1
	fi

	atomic_install "$tmp_file" "$RESOURCES_DIR/$listtype.${listname##*.}"
	echo -e "$list_ver" > "$TMP_DIR/$listtype.ver"
	atomic_install "$TMP_DIR/$listtype.ver" "$RESOURCES_DIR/$listtype.ver"
	log "[$(to_upper "$listtype")] Updated to $list_ver."
}

update_srs() {
	local tag="$1"
	local url="$2"
	local tmp_file="$TMP_DIR/$tag.srs"
	local ver_file="$TMP_DIR/$tag.ver"
	local lock="$RUN_DIR/update_resources-$tag.lock"

	exec 201>"$lock"
	if ! flock -n 201 >/dev/null 2>&1; then
		log "[$(to_upper "$tag")] A task is already running."
		return 2
	fi

	rm -f "$tmp_file"
	if ! fetch_file "$url" "$tmp_file"; then
		rm -f "$tmp_file"
		log "[$(to_upper "$tag")] Update failed."
		return 1
	fi

	atomic_install "$tmp_file" "$RESOURCES_DIR/$tag.srs"
	date +%Y%m%d%H%M%S > "$ver_file"
	atomic_install "$ver_file" "$RESOURCES_DIR/$tag.ver"
	log "[$(to_upper "$tag")] Updated."
}

case "${1:-}" in
"china_ip4")
	check_list_update "$1" "1715173329/IPCIDR-CHINA" "master" "ipv4.txt"
	;;
"china_ip6")
	check_list_update "$1" "1715173329/IPCIDR-CHINA" "master" "ipv6.txt"
	;;
"gfw_list")
	check_list_update "$1" "Loyalsoldier/v2ray-rules-dat" "release" "gfw.txt"
	;;
"china_list")
	check_list_update "$1" "Loyalsoldier/v2ray-rules-dat" "release" "direct-list.txt" && \
		sed -i -e "s/full://g" -e "/:/d" "$RESOURCES_DIR/china_list.txt"
	;;
"geoip-cn")
	update_srs "$1" "https://fastly.jsdelivr.net/gh/1715173329/IPCIDR-CHINA@rule-set/cn.srs"
	;;
"geosite-cn")
	update_srs "$1" "https://fastly.jsdelivr.net/gh/1715173329/sing-geosite@rule-set-unstable/geosite-geolocation-cn.srs"
	;;
"geosite-noncn")
	update_srs "$1" "https://fastly.jsdelivr.net/gh/1715173329/sing-geosite@rule-set-unstable/geosite-geolocation-!cn.srs"
	;;
*)
	echo -e "Usage: $0 <china_ip4 / china_ip6 / gfw_list / china_list / geoip-cn / geosite-cn / geosite-noncn>"
	exit 1
	;;
esac
