#!/bin/sh
set -eu

CONF="homeproxy_gateway"
RUN_DIR="/var/run/homeproxy-gateway"
LOG_PATH="$RUN_DIR/homeproxy-gateway.log"
VLESS_NODE_FILTER="${VLESS_NODE_FILTER:-reality}"
VLESS_HEALTH_URL="${VLESS_HEALTH_URL:-https://www.gstatic.com/generate_204}"

mkdir -p "$RUN_DIR"

log() {
	echo -e "$(date "+%Y-%m-%d %H:%M:%S") [FIXUP] $*" >> "$LOG_PATH"
}

section_type() {
	uci -q get "$CONF.$1" || true
}

valid_outbound() {
	local value="$1" allow_empty="${2:-0}" type
	if [ -z "$value" ]; then
		[ "$allow_empty" = "1" ]
		return
	fi

	case "$value" in
		nil|direct-out|block-out)
			return 0
			;;
	esac

	type="$(section_type "$value")"
	[ "$type" = "routing_node" ] || [ "$type" = "node" ]
}

valid_dns_server() {
	local value="$1" allow_empty="${2:-0}" type
	if [ -z "$value" ]; then
		[ "$allow_empty" = "1" ]
		return
	fi

	case "$value" in
		auto-dns|default-dns|system-dns)
			return 0
			;;
	esac

	type="$(section_type "$value")"
	[ "$type" = "dns_server" ]
}

valid_node_target() {
	local value="$1" type
	case "$value" in
		urltest|direct-out|block-out)
			return 0
			;;
	esac

	type="$(section_type "$value")"
	[ "$type" = "node" ]
}

node_exists() {
	[ "$(section_type "$1")" = "node" ]
}

set_outbound_if_invalid() {
	local option="$1" fallback="$2" allow_empty="${3:-0}" value
	value="$(uci -q get "$CONF.$option" || true)"
	valid_outbound "$value" "$allow_empty" && return 0
	uci -q set "$CONF.$option=$fallback" || true
}

set_dns_if_invalid() {
	local option="$1" fallback="$2" allow_empty="${3:-0}" value
	value="$(uci -q get "$CONF.$option" || true)"
	valid_dns_server "$value" "$allow_empty" && return 0
	uci -q set "$CONF.$option=$fallback" || true
}

set_if_empty() {
	local option="$1" fallback="$2"
	[ -n "$(uci -q get "$CONF.$option" || true)" ] && return 0
	uci -q set "$CONF.$option=$fallback" || true
}

set_if_legacy_default() {
	local option="$1" legacy="$2" fallback="$3" value
	value="$(uci -q get "$CONF.$option" || true)"
	if [ -z "$value" ] || [ "$value" = "$legacy" ]; then
		uci -q set "$CONF.$option=$fallback" || true
	fi
}

ensure_gateway_runtime_defaults() {
	set_if_legacy_default "infra.mixed_port" "5330" "5530"
	set_if_legacy_default "infra.redirect_port" "5331" "5531"
	set_if_legacy_default "infra.tproxy_port" "5332" "5532"
	set_if_legacy_default "infra.dns_port" "5333" "5533"
	set_if_empty "infra.dns_fallback_china_port" "5534"
	set_if_empty "infra.dns_fallback_remote_port" "5535"
	set_if_legacy_default "infra.tun_name" "singtun0" "hpgw0"
	set_if_legacy_default "infra.table_mark" "100" "200"
	set_if_legacy_default "infra.self_mark" "100" "200"
	set_if_legacy_default "infra.tproxy_mark" "101" "201"
	set_if_legacy_default "infra.tun_mark" "102" "202"
}

ensure_client_enabled_compat() {
	local enabled main_node routing_mode

	enabled="$(uci -q get "$CONF.config.enabled" || true)"
	[ -z "$enabled" ] || return 0

	main_node="$(uci -q get "$CONF.config.main_node" || true)"
	routing_mode="$(uci -q get "$CONF.config.routing_mode" || true)"

	if { [ -n "$main_node" ] && [ "$main_node" != "nil" ]; } || [ "$routing_mode" = "custom" ]; then
		log "enabling client for legacy config with an existing outbound selection"
		uci -q set "$CONF.config.enabled=1" || true
	fi
}

cleanup_stale_homeproxy_firewall_includes() {
	[ ! -x /etc/init.d/homeproxy ] || return 0

	if uci -q get firewall.homeproxy_forward >/dev/null 2>&1 || \
		uci -q get firewall.homeproxy_input >/dev/null 2>&1 || \
		uci -q get firewall.homeproxy_post >/dev/null 2>&1; then
		log "removing stale HomeProxy firewall includes; original HomeProxy service is not installed"
		uci -q delete firewall.homeproxy_forward || true
		uci -q delete firewall.homeproxy_input || true
		uci -q delete firewall.homeproxy_post || true
		uci -q commit firewall || true
	fi
}

cleanup_stale_homeproxy_runtime() {
	[ ! -x /etc/init.d/homeproxy ] || return 0
	pidof homeproxy >/dev/null 2>&1 && return 0

	if [ -d /var/run/homeproxy ] || [ -d /tmp/run/homeproxy ] || [ -e /tmp/lock/procd_homeproxy.lock ]; then
		log "removing stale HomeProxy runtime files; original HomeProxy service is not installed"
		rm -rf /var/run/homeproxy /tmp/run/homeproxy /tmp/lock/procd_homeproxy.lock
	fi
}

enforce_gateway_dns_policy() {
	set_if_empty "routing.bypass_cn_traffic" "1"
	set_dns_if_invalid "routing.default_outbound_dns" "dns_china_fallback" 0
	set_dns_if_invalid "dns.default_server" "dns_remote_fallback" 0
	set_dns_if_invalid "dns_cn_direct.server" "dns_china_fallback" 0
	set_dns_if_invalid "dns_noncn_proxy.server" "dns_remote_fallback" 0
}

ensure_custom_builtin_dns_fields() {
	local routing_mode dns_server china_dns_server
	routing_mode="$(uci -q get "$CONF.config.routing_mode" || true)"
	[ "$routing_mode" = "custom" ] || return 0

	dns_server="$(uci -q get "$CONF.config.dns_server" || true)"
	case "$dns_server" in
		""|"wan"|"223.5.5.5"|"119.29.29.29"|"117.50.10.10"|"210.2.4.8")
			uci -q set "$CONF.config.dns_server=8.8.8.8" || true
			;;
	esac

	china_dns_server="$(uci -q get "$CONF.config.china_dns_server" || true)"
	case "$china_dns_server" in
		""|"wan")
			uci -q set "$CONF.config.china_dns_server=223.5.5.5" || true
			;;
	esac
}

first_node_by_type() {
	local node_type="$1"
	uci -q show "$CONF" \
		| sed -n "s/^${CONF}\.\([^.]*\)=node$/\1/p" \
		| while IFS= read -r section; do
			[ "$(uci -q get "${CONF}.${section}.type" || true)" = "$node_type" ] || continue
			echo "$section"
			break
		done
}

node_is_complete_reality_vless() {
	local section="$1"
	[ "$(uci -q get "${CONF}.${section}.type" || true)" = "vless" ] || return 1
	[ "$(uci -q get "${CONF}.${section}.tls" || true)" = "1" ] || return 1
	[ "$(uci -q get "${CONF}.${section}.tls_reality" || true)" = "1" ] || return 1
	[ -n "$(uci -q get "${CONF}.${section}.tls_sni" || true)" ] || return 1
	[ -n "$(uci -q get "${CONF}.${section}.tls_reality_public_key" || true)" ] || return 1
	[ -n "$(uci -q get "${CONF}.${section}.uuid" || true)" ] || return 1
	[ -n "$(uci -q get "${CONF}.${section}.address" || true)" ] || return 1
	[ -n "$(uci -q get "${CONF}.${section}.port" || true)" ] || return 1
}

build_all_vless_nodes() {
	uci -q show "$CONF" \
		| sed -n "s/^${CONF}\.\([^.]*\)=node$/\1/p" \
		| while IFS= read -r section; do
			[ "$(uci -q get "${CONF}.${section}.type" || true)" = "vless" ] || continue
			echo "$section"
		done
}

build_vless_urltest_nodes() {
	case "$VLESS_NODE_FILTER" in
		none|all)
			build_all_vless_nodes
			;;
		reality|complete-reality|*)
			build_all_vless_nodes | while IFS= read -r section; do
				node_is_complete_reality_vless "$section" || continue
				echo "$section"
			done
			;;
	esac
}

filter_existing_nodes() {
	while IFS= read -r section; do
		[ -n "$section" ] || continue
		node_exists "$section" || continue
		echo "$section"
	done
}

set_node_list() {
	local option="$1" nodes="$2" node
	uci -q delete "$CONF.$option" || true
	for node in $nodes; do
		uci -q add_list "$CONF.$option=$node" || true
	done
}

clean_node_list() {
	local option="$1" fallback="$2" current cleaned
	current="$(uci -q get "$CONF.$option" || true)"
	cleaned="$(printf '%s\n' $current | filter_existing_nodes | sed '/^$/d' || true)"
	if [ -z "$cleaned" ]; then
		cleaned="$(printf '%s\n' $fallback | filter_existing_nodes | sed '/^$/d' || true)"
	fi
	if [ "$current" != "$cleaned" ]; then
		set_node_list "$option" "$cleaned"
	fi
	printf '%s\n' "$cleaned"
}

ensure_hysteria2_legacy_certificate_compat() {
	uci -q show "$CONF" \
		| sed -n "s/^${CONF}\.\([^.]*\)=node$/\1/p" \
		| while IFS= read -r section; do
			[ "$(uci -q get "${CONF}.${section}.type" || true)" = "hysteria2" ] || continue
			uci -q set "${CONF}.${section}.tls_insecure=1" || true
		done
}

ensure_vless_urltest_group() {
	local nodes candidates
	candidates="$(build_vless_urltest_nodes | sed '/^$/d' || true)"
	[ -n "$candidates" ] || candidates="$(build_all_vless_nodes | sed '/^$/d' || true)"
	[ -n "$candidates" ] || return 0

	clean_node_list "config.main_urltest_nodes" "$candidates" >/dev/null
	[ -n "$(uci -q get "$CONF.config.main_urltest_url" || true)" ] || \
		uci -q set "$CONF.config.main_urltest_url=$VLESS_HEALTH_URL" || true
	[ -n "$(uci -q get "$CONF.config.main_urltest_interval" || true)" ] || \
		uci -q set "$CONF.config.main_urltest_interval=300" || true
	[ -n "$(uci -q get "$CONF.config.main_urltest_tolerance" || true)" ] || \
		uci -q set "$CONF.config.main_urltest_tolerance=50" || true
	[ -n "$(uci -q get "$CONF.config.main_udp_urltest_url" || true)" ] || \
		uci -q set "$CONF.config.main_udp_urltest_url=$VLESS_HEALTH_URL" || true
	[ -n "$(uci -q get "$CONF.config.main_udp_urltest_interval" || true)" ] || \
		uci -q set "$CONF.config.main_udp_urltest_interval=300" || true
	[ -n "$(uci -q get "$CONF.config.main_udp_urltest_tolerance" || true)" ] || \
		uci -q set "$CONF.config.main_udp_urltest_tolerance=50" || true

	uci -q set "$CONF.gateway_vless_auto=routing_node" || true
	set_if_empty "gateway_vless_auto.label" "VLESS 自动优选"
	set_if_empty "gateway_vless_auto.enabled" "1"
	set_if_empty "gateway_vless_auto.node" "urltest"
	[ -n "$(uci -q get "$CONF.gateway_vless_auto.urltest_url" || true)" ] || \
		uci -q set "$CONF.gateway_vless_auto.urltest_url=$VLESS_HEALTH_URL" || true
	[ -n "$(uci -q get "$CONF.gateway_vless_auto.urltest_interval" || true)" ] || \
		uci -q set "$CONF.gateway_vless_auto.urltest_interval=300" || true
	[ -n "$(uci -q get "$CONF.gateway_vless_auto.urltest_tolerance" || true)" ] || \
		uci -q set "$CONF.gateway_vless_auto.urltest_tolerance=50" || true
	[ -n "$(uci -q get "$CONF.gateway_vless_auto.urltest_idle_timeout" || true)" ] || \
		uci -q set "$CONF.gateway_vless_auto.urltest_idle_timeout=1800" || true
	[ -n "$(uci -q get "$CONF.gateway_vless_auto.urltest_interrupt_exist_connections" || true)" ] || \
		uci -q set "$CONF.gateway_vless_auto.urltest_interrupt_exist_connections=0" || true
	clean_node_list "gateway_vless_auto.urltest_nodes" "$candidates" >/dev/null
}

ensure_urltest_routing_nodes_have_members() {
	local nodes section
	nodes="$(clean_node_list "config.main_urltest_nodes" "$(build_vless_urltest_nodes | sed '/^$/d' || true)")"
	[ -n "$nodes" ] || nodes="$(build_all_vless_nodes | sed '/^$/d' || true)"
	[ -n "$nodes" ] || return 0

	uci -q show "$CONF" \
		| sed -n "s/^${CONF}\.\([^.]*\)=routing_node$/\1/p" \
		| while IFS= read -r section; do
			[ "$(uci -q get "${CONF}.${section}.node" || true)" = "urltest" ] || continue
			[ -n "$(uci -q get "${CONF}.${section}.urltest_url" || true)" ] || \
				uci -q set "${CONF}.${section}.urltest_url=$VLESS_HEALTH_URL" || true
			[ -n "$(uci -q get "${CONF}.${section}.urltest_interval" || true)" ] || \
				uci -q set "${CONF}.${section}.urltest_interval=300" || true
			[ -n "$(uci -q get "${CONF}.${section}.urltest_tolerance" || true)" ] || \
				uci -q set "${CONF}.${section}.urltest_tolerance=50" || true
			[ -n "$(uci -q get "${CONF}.${section}.urltest_idle_timeout" || true)" ] || \
				uci -q set "${CONF}.${section}.urltest_idle_timeout=1800" || true
			[ -n "$(uci -q get "${CONF}.${section}.urltest_interrupt_exist_connections" || true)" ] || \
				uci -q set "${CONF}.${section}.urltest_interrupt_exist_connections=0" || true
			clean_node_list "${section}.urltest_nodes" "$nodes" >/dev/null
		done
}

ensure_main_node() {
	local routing_mode main_node main_node_type gateway_node vless_nodes
	routing_mode="$(uci -q get "$CONF.config.routing_mode" || true)"
	main_node="$(uci -q get "$CONF.config.main_node" || true)"
	vless_nodes="$(clean_node_list "config.main_urltest_nodes" "$(build_vless_urltest_nodes | sed '/^$/d' || true)")"
	main_node_type=""
	if [ -n "$main_node" ] && [ "$main_node" != "nil" ] && [ "$main_node" != "urltest" ]; then
		main_node_type="$(uci -q get "$CONF.${main_node}.type" || true)"
		if [ -z "$main_node_type" ]; then
			log "main node '$main_node' no longer exists; selecting an available node"
			main_node=""
		fi
	fi
	gateway_node="$(uci -q get "$CONF.gateway_main.node" || true)"
	if [ -z "$gateway_node" ] || [ "$gateway_node" = "nil" ] || ! valid_node_target "$gateway_node"; then
		gateway_node="$(first_node_by_type vless)"
		[ -n "$gateway_node" ] || gateway_node="$(first_node_by_type hysteria2)"
	fi

	if [ "$routing_mode" != "custom" ] && [ -n "$vless_nodes" ] && { [ -z "$main_node" ] || [ "$main_node" = "nil" ]; }; then
		uci -q set "$CONF.config.main_node=urltest" || true
		uci -q set "$CONF.config.main_udp_node=same" || true
		uci -q set "$CONF.gateway_main.node=${gateway_node:-urltest}" || true
	elif [ "$routing_mode" != "custom" ] && { [ -z "$main_node" ] || [ "$main_node" = "nil" ]; }; then
		if [ -n "$gateway_node" ]; then
			uci -q set "$CONF.config.main_node=$gateway_node" || true
			uci -q set "$CONF.gateway_main.node=$gateway_node" || true
		else
			log "no proxy node found for non-custom routing mode; keeping user-selected routing mode"
		fi
	fi
}

ensure_custom_presets() {
	local main_node vless_auto_enabled default_proxy_outbound presets_initialized
	main_node="$(uci -q get "$CONF.config.main_node" || true)"
	vless_auto_enabled="$(uci -q get "$CONF.gateway_vless_auto.enabled" || true)"
	presets_initialized="$(uci -q get "$CONF.migration.custom_presets_v2" || true)"
	if [ "$vless_auto_enabled" = "1" ]; then
		default_proxy_outbound="gateway_vless_auto"
	elif [ -n "$main_node" ] && [ "$main_node" != "nil" ]; then
		default_proxy_outbound="gateway_main"
	else
		default_proxy_outbound="direct-out"
	fi

	uci -q set "$CONF.gateway_direct=routing_node" || true
	set_if_empty "gateway_direct.label" "内置直连"
	set_if_empty "gateway_direct.enabled" "1"
	set_if_empty "gateway_direct.node" "direct-out"

	uci -q set "$CONF.gateway_block=routing_node" || true
	set_if_empty "gateway_block.label" "内置拒绝"
	set_if_empty "gateway_block.enabled" "1"
	set_if_empty "gateway_block.node" "block-out"

	if [ -n "$main_node" ] && [ "$main_node" != "nil" ]; then
		uci -q set "$CONF.gateway_main=routing_node" || true
		set_if_empty "gateway_main.label" "默认代理节点"
		set_if_empty "gateway_main.enabled" "1"
		valid_node_target "$(uci -q get "$CONF.gateway_main.node" || true)" || \
			uci -q set "$CONF.gateway_main.node=$main_node" || true
	fi
	set_dns_if_invalid "routing.default_outbound_dns" "dns_china_fallback" 0

	log "initializing local rule-set presets"
	uci -q set "$CONF.rs_geoip_cn=ruleset" || true
	set_if_empty "rs_geoip_cn.label" "中国 IP"
	set_if_empty "rs_geoip_cn.enabled" "1"
	set_if_empty "rs_geoip_cn.type" "local"
	set_if_empty "rs_geoip_cn.format" "binary"
	set_if_empty "rs_geoip_cn.path" "/etc/homeproxy-gateway/resources/geoip-cn.srs"
	set_if_empty "rs_geoip_cn.url" "https://fastly.jsdelivr.net/gh/1715173329/IPCIDR-CHINA@rule-set/cn.srs"
	set_outbound_if_invalid "rs_geoip_cn.outbound" "direct-out" 1
	set_if_empty "rs_geoip_cn.update_interval" "1d"

	uci -q set "$CONF.rs_geosite_cn=ruleset" || true
	set_if_empty "rs_geosite_cn.label" "中国域名"
	set_if_empty "rs_geosite_cn.enabled" "1"
	set_if_empty "rs_geosite_cn.type" "local"
	set_if_empty "rs_geosite_cn.format" "binary"
	set_if_empty "rs_geosite_cn.path" "/etc/homeproxy-gateway/resources/geosite-cn.srs"
	set_if_empty "rs_geosite_cn.url" "https://fastly.jsdelivr.net/gh/1715173329/sing-geosite@rule-set-unstable/geosite-geolocation-cn.srs"
	set_outbound_if_invalid "rs_geosite_cn.outbound" "direct-out" 1
	set_if_empty "rs_geosite_cn.update_interval" "1d"

	uci -q set "$CONF.rs_geosite_noncn=ruleset" || true
	set_if_empty "rs_geosite_noncn.label" "海外域名"
	set_if_empty "rs_geosite_noncn.enabled" "1"
	set_if_empty "rs_geosite_noncn.type" "local"
	set_if_empty "rs_geosite_noncn.format" "binary"
	set_if_empty "rs_geosite_noncn.path" "/etc/homeproxy-gateway/resources/geosite-noncn.srs"
	set_if_empty "rs_geosite_noncn.url" "https://fastly.jsdelivr.net/gh/1715173329/sing-geosite@rule-set-unstable/geosite-geolocation-!cn.srs"
	set_outbound_if_invalid "rs_geosite_noncn.outbound" "direct-out" 1
	set_if_empty "rs_geosite_noncn.update_interval" "1d"

	uci -q get "$CONF.rule_private_direct" >/dev/null 2>&1 || {
		uci -q set "$CONF.rule_private_direct=routing_rule" || true
		uci -q set "$CONF.rule_private_direct.label=私有地址直连" || true
		uci -q set "$CONF.rule_private_direct.enabled=1" || true
		uci -q set "$CONF.rule_private_direct.ip_is_private=1" || true
		uci -q set "$CONF.rule_private_direct.action=route" || true
		uci -q set "$CONF.rule_private_direct.outbound=direct-out" || true
	}
	uci -q get "$CONF.rule_cn_direct" >/dev/null 2>&1 && uci -q delete "$CONF.rule_cn_direct" || true
	uci -q get "$CONF.rule_cn_domain_direct" >/dev/null 2>&1 || {
		uci -q set "$CONF.rule_cn_domain_direct=routing_rule" || true
		uci -q set "$CONF.rule_cn_domain_direct.label=中国域名直连" || true
		uci -q set "$CONF.rule_cn_domain_direct.enabled=1" || true
		uci -q delete "$CONF.rule_cn_domain_direct.rule_set" || true
		uci -q add_list "$CONF.rule_cn_domain_direct.rule_set=rs_geosite_cn" || true
		uci -q set "$CONF.rule_cn_domain_direct.action=route" || true
		uci -q set "$CONF.rule_cn_domain_direct.outbound=direct-out" || true
	}
	uci -q get "$CONF.rule_cn_ip_direct" >/dev/null 2>&1 || {
		uci -q set "$CONF.rule_cn_ip_direct=routing_rule" || true
		uci -q set "$CONF.rule_cn_ip_direct.label=中国 IP 直连" || true
		uci -q set "$CONF.rule_cn_ip_direct.enabled=1" || true
		uci -q delete "$CONF.rule_cn_ip_direct.rule_set" || true
		uci -q add_list "$CONF.rule_cn_ip_direct.rule_set=rs_geoip_cn" || true
		uci -q set "$CONF.rule_cn_ip_direct.action=route" || true
		uci -q set "$CONF.rule_cn_ip_direct.outbound=direct-out" || true
	}
	uci -q get "$CONF.rule_bt_direct" >/dev/null 2>&1 || {
		uci -q set "$CONF.rule_bt_direct=routing_rule" || true
		uci -q set "$CONF.rule_bt_direct.label=BT 直连" || true
		uci -q set "$CONF.rule_bt_direct.enabled=1" || true
		uci -q delete "$CONF.rule_bt_direct.protocol" || true
		uci -q add_list "$CONF.rule_bt_direct.protocol=bittorrent" || true
		uci -q set "$CONF.rule_bt_direct.action=route" || true
		uci -q set "$CONF.rule_bt_direct.outbound=direct-out" || true
	}
	uci -q get "$CONF.rule_noncn_proxy" >/dev/null 2>&1 || {
		uci -q set "$CONF.rule_noncn_proxy=routing_rule" || true
		uci -q set "$CONF.rule_noncn_proxy.label=海外域名代理" || true
		uci -q set "$CONF.rule_noncn_proxy.enabled=1" || true
		uci -q delete "$CONF.rule_noncn_proxy.rule_set" || true
		uci -q add_list "$CONF.rule_noncn_proxy.rule_set=rs_geosite_noncn" || true
		uci -q set "$CONF.rule_noncn_proxy.action=route" || true
		[ "$default_proxy_outbound" = "direct-out" ] || uci -q set "$CONF.rule_noncn_proxy.outbound=$default_proxy_outbound" || true
	}

	uci -q get "$CONF.dns_china" >/dev/null 2>&1 || uci -q set "$CONF.dns_china=dns_server" || true
	set_if_empty "dns_china.label" "国内 DNS"
	set_if_empty "dns_china.enabled" "1"
	set_if_empty "dns_china.type" "udp"
	set_if_empty "dns_china.server" "223.5.5.5"
	set_if_empty "dns_china.server_port" "53"
	set_outbound_if_invalid "dns_china.outbound" "direct-out" 1

	uci -q get "$CONF.dns_remote" >/dev/null 2>&1 || uci -q set "$CONF.dns_remote=dns_server" || true
	set_if_empty "dns_remote.label" "海外 DNS"
	set_if_empty "dns_remote.enabled" "1"
	set_if_empty "dns_remote.type" "tcp"
	set_if_empty "dns_remote.server" "8.8.8.8"
	set_if_empty "dns_remote.server_port" "53"
	if [ "$(uci -q get "$CONF.migration.remote_dns_outbound" || true)" != "1" ]; then
		if [ -z "$(uci -q get "$CONF.dns_remote.outbound" || true)" ] || [ "$(uci -q get "$CONF.dns_remote.outbound" || true)" = "direct-out" ]; then
			[ "$default_proxy_outbound" = "direct-out" ] || uci -q set "$CONF.dns_remote.outbound=$default_proxy_outbound" || true
		fi
		uci -q set "$CONF.migration.remote_dns_outbound=1" || true
	fi
	if [ "$(uci -q get "$CONF.dns_remote.server" || true)" = "8.8.8.8" ] && [ "$(uci -q get "$CONF.dns_remote.server_port" || true)" = "53" ]; then
		if [ -z "$(uci -q get "$CONF.dns_remote.outbound" || true)" ] || [ "$(uci -q get "$CONF.dns_remote.outbound" || true)" = "direct-out" ]; then
			[ "$default_proxy_outbound" = "direct-out" ] || uci -q set "$CONF.dns_remote.outbound=$default_proxy_outbound" || true
		fi
	fi
	set_outbound_if_invalid "dns_remote.outbound" "$default_proxy_outbound" 1

	uci -q get "$CONF.dns_china_fallback" >/dev/null 2>&1 || uci -q set "$CONF.dns_china_fallback=dns_server" || true
	set_if_empty "dns_china_fallback.label" "国内优先兜底 DNS"
	set_if_empty "dns_china_fallback.enabled" "1"
	set_if_empty "dns_china_fallback.type" "udp"
	uci -q set "$CONF.dns_china_fallback.server=127.0.0.1" || true
	uci -q set "$CONF.dns_china_fallback.server_port=$(uci -q get "$CONF.infra.dns_fallback_china_port" || echo 5534)" || true
	uci -q set "$CONF.dns_china_fallback.outbound=direct-out" || true

	uci -q get "$CONF.dns_remote_fallback" >/dev/null 2>&1 || uci -q set "$CONF.dns_remote_fallback=dns_server" || true
	set_if_empty "dns_remote_fallback.label" "海外优先兜底 DNS"
	set_if_empty "dns_remote_fallback.enabled" "1"
	set_if_empty "dns_remote_fallback.type" "udp"
	uci -q set "$CONF.dns_remote_fallback.server=127.0.0.1" || true
	uci -q set "$CONF.dns_remote_fallback.server_port=$(uci -q get "$CONF.infra.dns_fallback_remote_port" || echo 5535)" || true
	uci -q set "$CONF.dns_remote_fallback.outbound=direct-out" || true

	uci -q get "$CONF.dns_cn_direct" >/dev/null 2>&1 || uci -q set "$CONF.dns_cn_direct=dns_rule" || true
	set_if_empty "dns_cn_direct.label" "中国域名 DNS 直连"
	set_if_empty "dns_cn_direct.enabled" "1"
	if [ "$presets_initialized" != "1" ] && [ -z "$(uci -q get "$CONF.dns_cn_direct.rule_set" || true)" ]; then
		uci -q delete "$CONF.dns_cn_direct.rule_set" || true
		uci -q add_list "$CONF.dns_cn_direct.rule_set=rs_geosite_cn" || true
	fi
	set_if_empty "dns_cn_direct.action" "route"
	set_dns_if_invalid "dns_cn_direct.server" "dns_china_fallback" 0
	set_if_empty "dns_cn_direct.domain_strategy" "prefer_ipv4"

	uci -q get "$CONF.dns_noncn_proxy" >/dev/null 2>&1 || uci -q set "$CONF.dns_noncn_proxy=dns_rule" || true
	set_if_empty "dns_noncn_proxy.label" "海外域名 DNS 代理"
	set_if_empty "dns_noncn_proxy.enabled" "1"
	if [ "$presets_initialized" != "1" ] && [ -z "$(uci -q get "$CONF.dns_noncn_proxy.rule_set" || true)" ]; then
		uci -q delete "$CONF.dns_noncn_proxy.rule_set" || true
		uci -q add_list "$CONF.dns_noncn_proxy.rule_set=rs_geosite_noncn" || true
	fi
	set_if_empty "dns_noncn_proxy.action" "route"
	set_dns_if_invalid "dns_noncn_proxy.server" "dns_remote_fallback" 0
	set_if_empty "dns_noncn_proxy.domain_strategy" "prefer_ipv4"

	uci -q get "$CONF.dns_https_reject" >/dev/null 2>&1 || uci -q set "$CONF.dns_https_reject=dns_rule" || true
	set_if_empty "dns_https_reject.label" "拒绝 HTTPS/SVCB DNS"
	set_if_empty "dns_https_reject.enabled" "1"
	if [ "$presets_initialized" != "1" ] && [ -z "$(uci -q get "$CONF.dns_https_reject.query_type" || true)" ]; then
		uci -q delete "$CONF.dns_https_reject.query_type" || true
		uci -q add_list "$CONF.dns_https_reject.query_type=HTTPS" || true
		uci -q add_list "$CONF.dns_https_reject.query_type=SVCB" || true
	fi
	set_if_empty "dns_https_reject.action" "reject"
	set_outbound_if_invalid "rule_noncn_proxy.outbound" "$default_proxy_outbound" 0
	uci -q set "$CONF.migration.custom_presets_v2=1" || true
}

dns_default="$(uci -q get "$CONF.dns.default_server" || true)"
if [ "$dns_default" = "local-dns" ] && ! uci -q get "$CONF.local-dns" >/dev/null 2>&1; then
	uci -q set "$CONF.dns.default_server=dns_remote_fallback" || true
fi
[ -n "$(uci -q get "$CONF.dns.default_strategy" || true)" ] || \
	uci -q set "$CONF.dns.default_strategy=prefer_ipv4" || true

if [ "$(uci -q get "$CONF.migration.fallback_dns_labels" || true)" != "1" ]; then
	uci -q set "$CONF.migration.fallback_dns_labels=1" || true
fi

ensure_gateway_runtime_defaults
ensure_client_enabled_compat
cleanup_stale_homeproxy_firewall_includes
cleanup_stale_homeproxy_runtime
ensure_vless_urltest_group
ensure_urltest_routing_nodes_have_members
ensure_main_node
ensure_hysteria2_legacy_certificate_compat
ensure_custom_presets
ensure_custom_builtin_dns_fields
enforce_gateway_dns_policy

uci -q commit "$CONF" || true
