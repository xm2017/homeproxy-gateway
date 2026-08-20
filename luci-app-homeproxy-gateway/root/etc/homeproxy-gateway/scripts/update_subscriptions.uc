#!/usr/bin/ucode
/*
 * SPDX-License-Identifier: GPL-2.0-only
 *
 * Copyright (C) 2023 ImmortalWrt.org
 */

'use strict';

import { md5 } from 'digest';
import { open } from 'fs';
import { connect } from 'ubus';
import { cursor } from 'uci';

import { urldecode, urlencode } from 'luci.http';
import { init_action } from 'luci.sys';

import {
	wGET, decodeBase64Str, getTime, isEmpty, parseURL,
	validation, HP_DIR, RUN_DIR
} from '/etc/homeproxy-gateway/scripts/homeproxy.uc';

/* UCI config start */
const uci = cursor();

const uciconfig = 'homeproxy_gateway';
uci.load(uciconfig);

const ucimain = 'config',
      ucinode = 'node',
      ucisubscription = 'subscription';

const allow_insecure = uci.get(uciconfig, ucisubscription, 'allow_insecure') || '0',
      filter_mode = uci.get(uciconfig, ucisubscription, 'filter_nodes') || 'disabled',
      filter_keywords = uci.get(uciconfig, ucisubscription, 'filter_keywords') || [],
      packet_encoding = uci.get(uciconfig, ucisubscription, 'packet_encoding') || 'xudp',
      subscription_urls = uci.get(uciconfig, ucisubscription, 'subscription_url') || [],
      user_agent = uci.get(uciconfig, ucisubscription, 'user_agent'),
      via_proxy = uci.get(uciconfig, ucisubscription, 'update_via_proxy') || '0';

const routing_mode = uci.get(uciconfig, ucimain, 'routing_mode') || 'bypass_mainland_china';
let main_node, main_udp_node;
if (routing_mode !== 'custom') {
	main_node = uci.get(uciconfig, ucimain, 'main_node') || 'nil';
	main_udp_node = uci.get(uciconfig, ucimain, 'main_udp_node') || 'nil';
}
/* UCI config end */

/* String helper start */
function filter_check(name) {
	if (isEmpty(name) || filter_mode === 'disabled' || isEmpty(filter_keywords))
		return false;

	let ret = false;
	for (let i in filter_keywords) {
		const patten = regexp(i);
		if (match(name, patten))
			ret = true;
	}
	if (filter_mode === 'whitelist')
		ret = !ret;

	return ret;
}

function yaml_value(value) {
	value = trim(value || '');
	value = replace(value, /^['"]|['"]$/g, '');
	return value;
}

function clash_bool(value) {
	return (value === true || value === 'true' || value === '1') ? '1' : '0';
}

function parse_hysteria2_ports(value) {
	if (type(value) !== 'string' || !match(value, /^[0-9]+(?:-[0-9]+)?(?:,[0-9]+(?:-[0-9]+)?)*$/))
		return null;

	const ports = map(split(value, ','), (port) => replace(port, '-', ':'));
	return (length(ports) > 1 || match(ports[0], /:/)) ? ports : null;
}

function parse_hysteria2_uri(raw_uri) {
	const match_ports = match(raw_uri, /^(.+:)([0-9]+(?:-[0-9]+)?(?:,[0-9]+(?:-[0-9]+)?)*)([\/?#].*)?$/);
	if (!match_ports)
		return { url: parseURL('http://' + raw_uri) || {}, server_ports: null };

	const raw_ports = match_ports[2];
	const first_port = split(split(raw_ports, ',')[0], '-')[0];

	return {
		url: parseURL('http://' + match_ports[1] + first_port + (match_ports[3] || '')) || {},
		server_ports: parse_hysteria2_ports(raw_ports)
	};
}

function clash_reality_opts(uri) {
	return uri.reality_opts || uri['reality-opts'] || {};
}

function clash_transport(config, uri) {
	switch (uri.network || uri.type) {
	case 'grpc':
		config.transport = 'grpc';
		config.grpc_servicename = uri['grpc-service-name'] || uri.serviceName || uri['service-name'];
		break;
	case 'ws':
		const ws_headers = (type(uri['ws-headers']) === 'object') ? uri['ws-headers'] : {};
		config.transport = 'ws';
		config.ws_host = ws_headers.Host || uri.host || uri.servername || uri.sni;
		config.ws_path = uri['ws-path'] || uri.path;
		break;
	}
}

function parse_clash_inline(line) {
	const m = match(line, /^\s*-\s*\{(.+)\}\s*$/);
	if (!m)
		return null;

	let item = { nodetype: 'clash' };
	for (let pair in split(m[1], /\s*,\s*/)) {
		const kv = split(pair, /\s*:\s*/, 2);
		if (length(kv) === 2)
			item[trim(kv[0])] = yaml_value(kv[1]);
	}

	return item.name && item.type ? item : null;
}

function parse_clash_yaml(content) {
	let nodes = [],
	    current = null,
	    in_proxies = false;

	for (let line in split(replace(content, /\r\n?/g, '\n'), '\n')) {
		if (match(line, /^proxies:\s*$/)) {
			in_proxies = true;
			continue;
		}
		if (!in_proxies)
			continue;
		if (match(line, /^(proxy-groups|rules):\s*$/))
			break;

		const inline = parse_clash_inline(line);
		if (inline) {
			if (current)
				push(nodes, current);
			current = null;
			push(nodes, inline);
			continue;
		}

		let m = match(line, /^\s*-\s*name:\s*(.+)$/);
		if (m) {
			if (current)
				push(nodes, current);
			current = { nodetype: 'clash', name: yaml_value(m[1]) };
			continue;
		}

		m = match(line, /^\s+([A-Za-z0-9_-]+):\s*(.+)$/);
		if (current && m)
			current[m[1]] = yaml_value(m[2]);
	}
	if (current)
		push(nodes, current);

	return nodes;
}

function parse_subscription_content(content) {
	let nodes;
	try {
		nodes = json(content).servers || json(content);

		/* Shadowsocks SIP008 format */
		if (type(nodes) === 'array' && nodes[0] && nodes[0].server && nodes[0].method)
			map(nodes, (_, i) => nodes[i].nodetype = 'sip008');
		return (type(nodes) === 'array') ? nodes : [];
	} catch(e) {}

	if (match(content, /(^|\n)proxies:\s*(\n|$)/)) {
		nodes = parse_clash_yaml(content);
		if (!isEmpty(nodes))
			return nodes;
	}

	let decoded = decodeBase64Str(content);
	if (!decoded || !match(decoded, /:\/\//))
		decoded = content;

	return split(trim(replace(decoded, /\r\n?/g, '\n')), '\n');
}
/* String helper end */

/* Common var start */
const node_cache = {},
      node_result = [];

const ubus = connect();
const sing_features = ubus.call('luci.homeproxy_gateway', 'singbox_get_features', {}) || {};
/* Common var end */

/* Log */
system(`mkdir -p ${RUN_DIR}`);
function log(...args) {
	const logfile = open(`${RUN_DIR}/homeproxy-gateway.log`, 'a');
	logfile.write(`${getTime()} [SUBSCRIBE] ${join(' ', args)}\n`);
	logfile.close();
}

function ensure_custom_routing_presets() {
	let firstNode = null,
	    vlessNodes = [];

	uci.foreach(uciconfig, ucinode, (cfg) => {
		if (!firstNode)
			firstNode = cfg['.name'];
		if (cfg.type === 'vless')
			push(vlessNodes, cfg['.name']);
	});

	uci.set(uciconfig, 'gateway_direct', 'routing_node');
	if (!uci.get(uciconfig, 'gateway_direct', 'label'))
		uci.set(uciconfig, 'gateway_direct', 'label', '内置直连');
	if (!uci.get(uciconfig, 'gateway_direct', 'enabled'))
		uci.set(uciconfig, 'gateway_direct', 'enabled', '1');
	if (!uci.get(uciconfig, 'gateway_direct', 'node'))
		uci.set(uciconfig, 'gateway_direct', 'node', 'direct-out');

	uci.set(uciconfig, 'gateway_block', 'routing_node');
	if (!uci.get(uciconfig, 'gateway_block', 'label'))
		uci.set(uciconfig, 'gateway_block', 'label', '内置拒绝');
	if (!uci.get(uciconfig, 'gateway_block', 'enabled'))
		uci.set(uciconfig, 'gateway_block', 'enabled', '1');
	if (!uci.get(uciconfig, 'gateway_block', 'node'))
		uci.set(uciconfig, 'gateway_block', 'node', 'block-out');

	if (firstNode) {
		uci.set(uciconfig, 'gateway_main', 'routing_node');
		if (!uci.get(uciconfig, 'gateway_main', 'label'))
			uci.set(uciconfig, 'gateway_main', 'label', '默认代理节点');
		if (!uci.get(uciconfig, 'gateway_main', 'enabled'))
			uci.set(uciconfig, 'gateway_main', 'enabled', '1');
		if (!uci.get(uciconfig, 'gateway_main', 'node') || !uci.get(uciconfig, uci.get(uciconfig, 'gateway_main', 'node')))
			uci.set(uciconfig, 'gateway_main', 'node', firstNode);
	}

	if (length(vlessNodes)) {
		uci.set(uciconfig, 'gateway_vless_auto', 'routing_node');
		if (!uci.get(uciconfig, 'gateway_vless_auto', 'label'))
			uci.set(uciconfig, 'gateway_vless_auto', 'label', 'VLESS 自动优选');
		if (!uci.get(uciconfig, 'gateway_vless_auto', 'enabled'))
			uci.set(uciconfig, 'gateway_vless_auto', 'enabled', '1');
		if (!uci.get(uciconfig, 'gateway_vless_auto', 'node'))
			uci.set(uciconfig, 'gateway_vless_auto', 'node', 'urltest');
		if (!uci.get(uciconfig, 'gateway_vless_auto', 'urltest_url'))
			uci.set(uciconfig, 'gateway_vless_auto', 'urltest_url', 'https://www.gstatic.com/generate_204');
		if (!uci.get(uciconfig, 'gateway_vless_auto', 'urltest_interval'))
			uci.set(uciconfig, 'gateway_vless_auto', 'urltest_interval', '300');
		if (!uci.get(uciconfig, 'gateway_vless_auto', 'urltest_tolerance'))
			uci.set(uciconfig, 'gateway_vless_auto', 'urltest_tolerance', '50');
		if (!uci.get(uciconfig, 'gateway_vless_auto', 'urltest_idle_timeout'))
			uci.set(uciconfig, 'gateway_vless_auto', 'urltest_idle_timeout', '1800');
		if (!uci.get(uciconfig, 'gateway_vless_auto', 'urltest_interrupt_exist_connections'))
			uci.set(uciconfig, 'gateway_vless_auto', 'urltest_interrupt_exist_connections', '0');
		let currentUrltestNodes = filter(uci.get(uciconfig, 'gateway_vless_auto', 'urltest_nodes') || [], (v) => {
			return !!uci.get(uciconfig, v);
		});
		uci.set(uciconfig, 'gateway_vless_auto', 'urltest_nodes', length(currentUrltestNodes) ? currentUrltestNodes : vlessNodes);
	}
}

function parse_uri(uri) {
	let config, url, params;

	if (type(uri) === 'object') {
		if (uri.nodetype === 'sip008') {
			/* https://shadowsocks.org/guide/sip008.html */
			config = {
				label: uri.remarks,
				type: 'shadowsocks',
				address: uri.server,
				port: uri.server_port,
				shadowsocks_encrypt_method: uri.method,
				password: uri.password,
				shadowsocks_plugin: uri.plugin,
				shadowsocks_plugin_opts: uri.plugin_opts
			};
		} else if (uri.nodetype === 'clash') {
			switch (uri.type) {
			case 'ss':
				config = {
					label: uri.name,
					type: 'shadowsocks',
					address: uri.server,
					port: uri.port,
					shadowsocks_encrypt_method: uri.cipher,
					password: uri.password
				};
				break;
			case 'trojan':
				config = {
					label: uri.name,
					type: 'trojan',
					address: uri.server,
					port: uri.port,
					password: uri.password,
					tls: '1',
					tls_sni: uri.sni || uri.servername,
					tls_insecure: clash_bool(uri['skip-cert-verify'])
				};
				clash_transport(config, uri);
				break;
			case 'vmess':
				config = {
					label: uri.name,
					type: 'vmess',
					address: uri.server,
					port: uri.port,
					uuid: uri.uuid,
					vmess_alterid: uri.alterId || uri.aid || '0',
					vmess_encrypt: uri.cipher || 'auto',
					tls: clash_bool(uri.tls),
					tls_sni: uri.sni || uri.servername
				};
				clash_transport(config, uri);
				break;
			case 'vless':
				const reality_opts = clash_reality_opts(uri);
				config = {
					label: uri.name,
					type: 'vless',
					address: uri.server,
					port: uri.port,
					uuid: uri.uuid,
					tls: (uri.tls || uri.reality_opts || uri['reality-opts']) ? '1' : '0',
					tls_sni: uri.sni || uri.servername,
					tls_reality: (uri.reality_opts || uri['reality-opts']) ? '1' : '0',
					tls_reality_public_key: reality_opts.public_key,
					tls_reality_short_id: reality_opts.short_id,
					vless_flow: uri.flow
				};
				clash_transport(config, uri);
				break;
			case 'hysteria2':
			case 'hy2':
				if (!sing_features.with_quic) {
					log(sprintf('Skipping unsupported %s node: %s.', uri.type, uri.name || uri.server));
					log(sprintf('Please rebuild sing-box with %s support!', 'QUIC'));
					return null;
				}

				config = {
					label: uri.name,
					type: 'hysteria2',
					address: uri.server,
					port: uri.port,
					hysteria_hopping_port: parse_hysteria2_ports(uri.mport || uri.ports),
					hysteria_hop_interval: uri['hop-interval'] || uri.hop_interval,
					password: uri.password,
					hysteria_obfs_type: uri.obfs,
					hysteria_obfs_password: uri['obfs-password'],
					hysteria_down_mbps: uri.downmbps || uri.down,
					hysteria_up_mbps: uri.upmbps || uri.up,
					tls: '1',
					tls_sni: uri.sni || uri.peer,
					tls_alpn: uri.alpn ? split(uri.alpn, ',') : null,
					tls_insecure: clash_bool(uri['skip-cert-verify'] || uri.insecure)
				};
				break;
			}
		}
	} else if (type(uri) === 'string') {
		uri = split(trim(uri), '://');

		switch (uri[0]) {
		case 'anytls':
			/* https://github.com/anytls/anytls-go/blob/v0.0.8/docs/uri_scheme.md */
			url = parseURL('http://' + uri[1]) || {};
			params = url.searchParams || {};

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'anytls',
				address: url.hostname,
				port: url.port,
				password: urldecode(url.username),
				tls: '1',
				tls_sni: params.sni,
				tls_insecure: (params.insecure === '1') ? '1' : '0'
			};

			break;
		case 'http':
		case 'https':
			url = parseURL('http://' + uri[1]) || {};

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'http',
				address: url.hostname,
				port: url.port,
				username: url.username ? urldecode(url.username) : null,
				password: url.password ? urldecode(url.password) : null,
				tls: (uri[0] === 'https') ? '1' : '0'
			};

			break;
		case 'hysteria':
			/* https://github.com/HyNetwork/hysteria/wiki/URI-Scheme */
			url = parseURL('http://' + uri[1]) || {};
			params = url.searchParams || {};

			if (!sing_features.with_quic || (params.protocol && params.protocol !== 'udp')) {
				log(sprintf('Skipping unsupported %s node: %s.', uri[0], urldecode(url.hash) || url.hostname));
				if (!sing_features.with_quic)
					log(sprintf('Please rebuild sing-box with %s support!', 'QUIC'));

				return null;
			}

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'hysteria',
				address: url.hostname,
				port: url.port,
				hysteria_protocol: params.protocol || 'udp',
				hysteria_auth_type: params.auth ? 'string' : null,
				hysteria_auth_payload: params.auth,
				hysteria_obfs_password: params.obfsParam,
				hysteria_down_mbps: params.downmbps,
				hysteria_up_mbps: params.upmbps,
				tls: '1',
				tls_insecure: (params.insecure in ['true', '1']) ? '1' : '0',
				tls_sni: params.peer,
				tls_alpn: params.alpn
			};

			break;
		case 'hysteria2':
		case 'hy2':
			/* https://v2.hysteria.network/docs/developers/URI-Scheme/ */
			const hysteria2_uri = parse_hysteria2_uri(uri[1]);
			url = hysteria2_uri.url;
			params = url.searchParams || {};

			if (!sing_features.with_quic) {
				log(sprintf('Skipping unsupported %s node: %s.', uri[0], urldecode(url.hash) || url.hostname));
				log(sprintf('Please rebuild sing-box with %s support!', 'QUIC'));
				return null;
			}

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'hysteria2',
				address: url.hostname,
				port: url.port,
				hysteria_hopping_port: hysteria2_uri.server_ports || parse_hysteria2_ports(params.mport || params.ports),
				hysteria_hop_interval: params['hop-interval'] || params.hop_interval,
				password: url.username ? (
					urldecode(url.username + (url.password ? (':' + url.password) : ''))
				) : null,
				hysteria_obfs_type: params.obfs,
				hysteria_obfs_password: params['obfs-password'],
				hysteria_down_mbps: params.downmbps,
				hysteria_up_mbps: params.upmbps,
				tls: '1',
				tls_insecure: clash_bool(params.insecure),
				tls_sni: params.sni || params.peer,
				tls_alpn: params.alpn ? split(urldecode(params.alpn), ',') : null
			};

			break;
		case 'socks':
		case 'socks4':
		case 'socks4a':
		case 'socsk5':
		case 'socks5h':
			url = parseURL('http://' + uri[1]) || {};

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'socks',
				address: url.hostname,
				port: url.port,
				username: url.username ? urldecode(url.username) : null,
				password: url.password ? urldecode(url.password) : null,
				socks_version: (match(uri[0], /4/)) ? '4' : '5'
			};

			break;
		case 'ss':
			/* "Lovely" Shadowrocket format */
			const ss_suri = split(uri[1], '#');
			let ss_slabel = '';
			if (length(ss_suri) <= 2) {
				if (length(ss_suri) === 2)
					ss_slabel = '#' + urlencode(ss_suri[1]);
				if (decodeBase64Str(ss_suri[0]))
					uri[1] = decodeBase64Str(ss_suri[0]) + ss_slabel;
			}

			/* Legacy format is not supported, it should be never appeared in modern subscriptions */
			/* https://github.com/shadowsocks/shadowsocks-org/commit/78ca46cd6859a4e9475953ed34a2d301454f579e */

			/* SIP002 format https://shadowsocks.org/guide/sip002.html */
			url = parseURL('http://' + uri[1]) || {};

			let ss_userinfo = {};
			if (url.username && url.password)
				/* User info encoded with URIComponent */
				ss_userinfo = [url.username, urldecode(url.password)];
			else if (url.username)
				/* User info encoded with base64 */
				ss_userinfo = split(decodeBase64Str(urldecode(url.username)), ':', 2);

			let ss_plugin, ss_plugin_opts;
			if (url.search && url.searchParams.plugin) {
				const ss_plugin_info = split(url.searchParams.plugin, ';', 2);
				ss_plugin = ss_plugin_info[0];
				if (ss_plugin === 'simple-obfs')
					/* Fix non-standard plugin name */
					ss_plugin = 'obfs-local';
				ss_plugin_opts = ss_plugin_info[1];
			}

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'shadowsocks',
				address: url.hostname,
				port: url.port,
				shadowsocks_encrypt_method: ss_userinfo[0],
				password: ss_userinfo[1],
				shadowsocks_plugin: ss_plugin,
				shadowsocks_plugin_opts: ss_plugin_opts
			};

			break;
		case 'trojan':
			/* https://p4gefau1t.github.io/trojan-go/developer/url/ */
			url = parseURL('http://' + uri[1]) || {};
			params = url.searchParams || {};

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'trojan',
				address: url.hostname,
				port: url.port,
				password: urldecode(url.username),
				transport: (params.type !== 'tcp') ? params.type : null,
				tls: '1',
				tls_sni: params.sni
			};
			switch(params.type) {
			case 'grpc':
				config.grpc_servicename = params.serviceName;
				break;
			case 'ws':
				config.ws_host = params.host ? urldecode(params.host) : null;
				config.ws_path = params.path ? urldecode(params.path) : null;
				if (config.ws_path && match(config.ws_path, /\?ed=/)) {
					config.websocket_early_data_header = 'Sec-WebSocket-Protocol';
					config.websocket_early_data = split(config.ws_path, '?ed=')[1];
					config.ws_path = split(config.ws_path, '?ed=')[0];
				}
				break;
			}

			break;
		case 'tuic':
			/* https://github.com/daeuniverse/dae/discussions/182 */
			url = parseURL('http://' + uri[1]) || {};
			params = url.searchParams || {};

			if (!sing_features.with_quic) {
				log(sprintf('Skipping unsupported %s node: %s.', uri[0], urldecode(url.hash) || url.hostname));
				log(sprintf('Please rebuild sing-box with %s support!', 'QUIC'));

				return null;
			}

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'tuic',
				address: url.hostname,
				port: url.port,
				uuid: url.username,
				password: url.password ? urldecode(url.password) : null,
				tuic_congestion_control: params.congestion_control,
				tuic_udp_relay_mode: params.udp_relay_mode,
				tls: '1',
				tls_sni: params.sni,
				tls_alpn: params.alpn ? split(urldecode(params.alpn), ',') : null,
			};

			break;
		case 'vless':
			/* https://github.com/XTLS/Xray-core/discussions/716 */
			url = parseURL('http://' + uri[1]) || {};
			params = url.searchParams || {};

			/* Unsupported protocol */
			if (params.type === 'kcp') {
				log(sprintf('Skipping sunsupported %s node: %s.', uri[0], urldecode(url.hash) || url.hostname));
				return null;
			} else if (params.type === 'quic' && ((params.quicSecurity && params.quicSecurity !== 'none') || !sing_features.with_quic)) {
				log(sprintf('Skipping sunsupported %s node: %s.', uri[0], urldecode(url.hash) || url.hostname));
				if (!sing_features.with_quic)
					log(sprintf('Please rebuild sing-box with %s support!', 'QUIC'));

				return null;
			}

			config = {
				label: url.hash ? urldecode(url.hash) : null,
				type: 'vless',
				address: url.hostname,
				port: url.port,
				uuid: url.username,
				transport: (params.type !== 'tcp') ? params.type : null,
				tls: (params.security in ['tls', 'xtls', 'reality']) ? '1' : '0',
				tls_sni: params.sni,
				tls_alpn: params.alpn ? split(urldecode(params.alpn), ',') : null,
				tls_reality: (params.security === 'reality') ? '1' : '0',
				tls_reality_public_key: params.pbk ? urldecode(params.pbk) : null,
				tls_reality_short_id: params.sid,
				tls_utls: sing_features.with_utls ? params.fp : null,
				vless_flow: (params.security in ['tls', 'reality']) ? params.flow : null
			};
			switch(params.type) {
			case 'grpc':
				config.grpc_servicename = params.serviceName;
				break;
			case 'http':
			case 'tcp':
				if (params.type === 'http' || params.headerType === 'http') {
					config.http_host = params.host ? split(urldecode(params.host), ',') : null;
					config.http_path = params.path ? urldecode(params.path) : null;
				}
				break;
			case 'httpupgrade':
				config.httpupgrade_host = params.host ? urldecode(params.host) : null;
				config.http_path = params.path ? urldecode(params.path) : null;
				break;
			case 'ws':
				config.ws_host = params.host ? urldecode(params.host) : null;
				config.ws_path = params.path ? urldecode(params.path) : null;
				if (config.ws_path && match(config.ws_path, /\?ed=/)) {
					config.websocket_early_data_header = 'Sec-WebSocket-Protocol';
					config.websocket_early_data = split(config.ws_path, '?ed=')[1];
					config.ws_path = split(config.ws_path, '?ed=')[0];
				}
				break;
			}

			break;
		case 'vmess':
			/* "Lovely" shadowrocket format */
			if (match(uri, /&/)) {
				log(sprintf('Skipping unsupported %s format.', uri[0]));
				return null;
			}

			/* https://github.com/2dust/v2rayN/wiki/Description-of-VMess-share-link */
			try {
				uri = json(decodeBase64Str(uri[1])) || {};
			} catch(e) {
				log(sprintf('Skipping unsupported %s format.', uri[0]));
				return null;
			}

			if (uri.v != '2') {
				log(sprintf('Skipping unsupported %s format.', uri[0]));
				return null;
			/* Unsupported protocol */
			} else if (uri.net === 'kcp') {
				log(sprintf('Skipping unsupported %s node: %s.', uri[0], uri.ps || uri.add));
				return null;
			} else if (uri.net === 'quic' && ((uri.type && uri.type !== 'none') || uri.path || !sing_features.with_quic)) {
				log(sprintf('Skipping unsupported %s node: %s.', uri[0], uri.ps || uri.add));
				if (!sing_features.with_quic)
					log(sprintf('Please rebuild sing-box with %s support!', 'QUIC'));

				return null;
			}
			/*
			 * https://www.v2fly.org/config/protocols/vmess.html#vmess-md5-%E8%AE%A4%E8%AF%81%E4%BF%A1%E6%81%AF-%E6%B7%98%E6%B1%B0%E6%9C%BA%E5%88%B6
			 * else if (uri.aid && int(uri.aid) !== 0) {
			 * 	log(sprintf('Skipping unsupported %s node: %s.', uri[0], uri.ps || uri.add));
			 * 	return null;
			 * }
			 */

			config = {
				label: uri.ps ? urldecode(uri.ps) : null,
				type: 'vmess',
				address: uri.add,
				port: uri.port,
				uuid: uri.id,
				vmess_alterid: uri.aid,
				vmess_encrypt: uri.scy || 'auto',
				vmess_global_padding: '1',
				transport: (uri.net !== 'tcp') ? uri.net : null,
				tls: (uri.tls === 'tls') ? '1' : '0',
				tls_sni: uri.sni || uri.host,
				tls_alpn: uri.alpn ? split(uri.alpn, ',') : null,
				tls_utls: sing_features.with_utls ? uri.fp : null
			};
			switch (uri.net) {
			case 'grpc':
				config.grpc_servicename = uri.path;
				break;
			case 'h2':
			case 'tcp':
				if (uri.net === 'h2' || uri.type === 'http') {
					config.transport = 'http';
					config.http_host = uri.host ? split(uri.host, ',') : null;
					config.http_path = uri.path;
				}
				break;
			case 'httpupgrade':
				config.httpupgrade_host = uri.host;
				config.http_path = uri.path;
				break;
			case 'ws':
				config.ws_host = uri.host;
				config.ws_path = uri.path;
				if (config.ws_path && match(config.ws_path, /\?ed=/)) {
					config.websocket_early_data_header = 'Sec-WebSocket-Protocol';
					config.websocket_early_data = split(config.ws_path, '?ed=')[1];
					config.ws_path = split(config.ws_path, '?ed=')[0];
				}
				break;
			}

			break;
		}
	}

	if (!isEmpty(config)) {
		if (config.address)
			config.address = replace(config.address, /\[|\]/g, '');

		if (!validation('host', config.address) || !validation('port', config.port)) {
			log(sprintf('Skipping invalid %s node: %s.', config.type, config.label || 'NULL'));
			return null;
		} else if (!config.label)
			config.label = (validation('ip6addr', config.address) ?
				`[${config.address}]` : config.address) + ':' + config.port;
	}

	return config;
}

function main() {
	if (via_proxy !== '1') {
		log('Stopping service...');
		init_action('homeproxy-gateway', 'stop');
	}

	for (let url in subscription_urls) {
		url = replace(url, /#.*$/, '');
		const groupHash = md5(url);
		node_cache[groupHash] = {};

		const res = wGET(url, user_agent);
		if (isEmpty(res)) {
			log(sprintf('Failed to fetch resources from %s.', url));
			continue;
		}

			const nodes = parse_subscription_content(res);

		let count = 0;
		for (let node in nodes) {
			let config;
			if (!isEmpty(node))
				config = parse_uri(node);
			if (isEmpty(config))
				continue;

				const label = config.label;
				config.label = null;
				const confHash = md5(sprintf('%J', config)),
				      nameHash = md5(label),
				      sectionHash = md5(groupHash + ':' + label);
				config.label = label;

				if (filter_check(config.label))
					log(sprintf('Skipping blacklist node: %s.', config.label));
				else if (node_cache[groupHash][confHash] || node_cache[groupHash][sectionHash] || node_cache[groupHash][nameHash])
					log(sprintf('Skipping duplicate node: %s.', config.label));
				else {
				if (config.tls === '1' && allow_insecure === '1')
					config.tls_insecure = '1';
				if (config.type in ['vless', 'vmess'])
					config.packet_encoding = packet_encoding;

				config.grouphash = groupHash;
				push(node_result, []);
					push(node_result[length(node_result)-1], config);
					node_cache[groupHash][confHash] = config;
					node_cache[groupHash][sectionHash] = config;
					node_cache[groupHash][nameHash] = config;

				count++;
			}
		}

		if (count == 0)
			log(sprintf('No valid node found in %s.', url));
		else
			log(sprintf('Successfully fetched %s nodes of total %s from %s.', count, length(nodes), url));
	}

	if (isEmpty(node_result)) {
		log('Failed to update subscriptions: no valid node found.');

		if (via_proxy !== '1') {
			log('Starting service...');
			init_action('homeproxy-gateway', 'start');
		}

		return false;
	}

	let added = 0, removed = 0;
	uci.foreach(uciconfig, ucinode, (cfg) => {
		/* Nodes created by the user */
		if (!cfg.grouphash)
			return null;

		/* Empty object - failed to fetch nodes */
		if (length(node_cache[cfg.grouphash]) === 0)
			return null;

		if (!node_cache[cfg.grouphash] || !node_cache[cfg.grouphash][cfg['.name']]) {
			uci.delete(uciconfig, cfg['.name']);
			removed++;

			log(sprintf('Removing node: %s.', cfg.label || cfg['name']));
		} else {
			map(keys(cfg), (v) => {
				if (v in node_cache[cfg.grouphash][cfg['.name']])
					uci.set(uciconfig, cfg['.name'], v, node_cache[cfg.grouphash][cfg['.name']][v]);
				else
					uci.delete(uciconfig, cfg['.name'], v);
			});
			node_cache[cfg.grouphash][cfg['.name']].isExisting = true;
		}
	});
	for (let nodes in node_result)
		map(nodes, (node) => {
			if (node.isExisting)
				return null;

			const sectionHash = md5(node.grouphash + ':' + node.label);
			uci.set(uciconfig, sectionHash, 'node');
			map(keys(node), (v) => uci.set(uciconfig, sectionHash, v, node[v]));

			added++;
			log(sprintf('Adding node: %s.', node.label));
		});
		uci.commit(uciconfig);
		ensure_custom_routing_presets();
		uci.commit(uciconfig);

		let need_restart = (via_proxy !== '1');
	if (!isEmpty(main_node)) {
		const first_server = uci.get_first(uciconfig, ucinode);
		if (first_server) {
			let main_urltest_nodes;
			if (main_node === 'urltest') {
				main_urltest_nodes = filter(uci.get(uciconfig, ucimain, 'main_urltest_nodes'), (v) => {
					if (!uci.get(uciconfig, v)) {
						log(sprintf('Node %s is gone, removing from urltest list.', v));
						return false;
					}
					return true;
				});
				uci.set(uciconfig, ucimain, 'main_urltest_nodes', main_urltest_nodes);
			}

			if ((main_node === 'urltest') ? !length(main_urltest_nodes) : !uci.get(uciconfig, main_node)) {
				uci.set(uciconfig, ucimain, 'main_node', first_server);
				uci.commit(uciconfig);
				need_restart = true;

				log('Main node is gone, switching to the first node.');
			}

			if (!isEmpty(main_udp_node) && main_udp_node !== 'same') {
				let main_udp_urltest_nodes;
				if (main_udp_node === 'urltest') {
					main_udp_urltest_nodes = filter(uci.get(uciconfig, ucimain, 'main_udp_urltest_nodes'), (v) => {
						if (!uci.get(uciconfig, v)) {
							log(sprintf('Node %s is gone, removing from urltest list.', v));
							return false;
						}
						return true;
					});
					uci.set(uciconfig, ucimain, 'main_udp_urltest_nodes', main_udp_urltest_nodes);
				}

				if ((main_udp_node === 'urltest') ? !length(main_udp_urltest_nodes) : !uci.get(uciconfig, main_udp_node)) {
					uci.set(uciconfig, ucimain, 'main_udp_node', first_server);
					uci.commit(uciconfig);
					need_restart = true;

					log('Main UDP node is gone, switching to the first node.');
				}
			}
		} else {
			uci.set(uciconfig, ucimain, 'main_node', 'nil');
			uci.set(uciconfig, ucimain, 'main_udp_node', 'nil');
			uci.commit(uciconfig);
			need_restart = true;

			log('No available node, disable tproxy.');
		}
	}

	if (need_restart) {
		log('Restarting service...');
		init_action('homeproxy-gateway', 'stop');
		init_action('homeproxy-gateway', 'start');
	}

	log(sprintf('%s nodes added, %s removed.', added, removed));
	log('Successfully updated subscriptions.');
}

if (!isEmpty(subscription_urls))
	try {
		call(main);
	} catch(e) {
		log('[FATAL ERROR] An error occurred during updating subscriptions:');
		log(sprintf('%s: %s', e.type, e.message));
		log(e.stacktrace[0].context);

		log('Restarting service...');
		init_action('homeproxy-gateway', 'stop');
		init_action('homeproxy-gateway', 'start');
	}
