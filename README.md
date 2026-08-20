# HomeProxy Gateway OpenWrt Plugin Edition

## 中文

OpenWrt 插件版是一个可直接安装到 OpenWrt/Kwrt 的 LuCI 插件。它从 HomeProxy 逻辑派生，但改名为 HomeProxy Gateway，避免与原版 HomeProxy 的包名、UCI 配置、服务脚本、LuCI 菜单、nftables 链和资源目录冲突。

当前轻量包版本：`1.0.60-1`。

### 作用

- 在 LuCI 中提供 `Services -> HomeProxy Gateway` 管理界面。
- 管理 sing-box 客户端、服务端、节点、订阅、DNS、规则集和自定义路由。
- 内置默认 DNS 服务器、DNS 规则、规则集和离线规则数据。
- 首次安装释放本地规则数据，不依赖首次启动联网下载。
- 手动更新或定时更新时才联网下载，并原子覆盖 `/etc/homeproxy-gateway/resources/` 中的资源文件。
- 支持和原版 HomeProxy 同时安装；不建议两个服务同时启用，除非你明确处理端口、TUN、mark 和透明代理冲突。

### 目标基线

当前主要面向：

```text
Kwrt 25.12.0-rc2 01.12.2026 by Kiddin'
LuCI branch 27.005.68623~6984d4d
x86_64 / aarch64
```

轻量包不内置 sing-box 二进制，但依赖 Gateway 私有 sing-box 包，避免复用原 HomeProxy 的系统 sing-box：

```text
sing-box-homeproxy-gateway
firewall4
kmod-nft-tproxy
ucode-mod-digest
jsonfilter
wget-ssl
ca-bundle
```

### 运行名称

| 项目 | 名称 |
|---|---|
| LuCI 菜单 | `Services -> HomeProxy Gateway` |
| 包名 | `homeproxy-gateway` |
| UCI 配置 | `/etc/config/homeproxy_gateway` |
| 服务 | `/etc/init.d/homeproxy-gateway` |
| 数据目录 | `/etc/homeproxy-gateway` |
| 运行目录 | `/var/run/homeproxy-gateway` |
| 默认资源 | `/usr/share/homeproxy-gateway/default-resources/` |
| nft 前缀 | `homeproxy_gateway_*` |

### 目录

```text
openwrt-plugin/
  luci-app-homeproxy-gateway/
  sing-box-homeproxy-gateway/
  scripts/
```

`luci-app-homeproxy-gateway/` 是主要 LuCI 插件。  
`sing-box-homeproxy-gateway/` 是 Gateway 专用 sing-box 包，安装到 `/usr/libexec/homeproxy-gateway/sing-box`。  
`scripts/` 提供手工打包、SDK 打包、依赖下载和离线包组装；手工包会内置 Gateway 自己的 `homeproxy-gateway` / `homeproxy` 翻译文件，并同时覆盖 `zh-cn` 与当前 Kwrt 常见的 `en` 会话语言。

### 构建轻量 IPK

推荐优先使用轻量 LuCI 包加 `sing-box-homeproxy-gateway` 私有二进制包。LuCI 包本身不塞入 sing-box 二进制，安装体积更小，也能降低 LuCI 上传安装中断的概率，同时运行时不会复用原 HomeProxy 的 `/usr/bin/sing-box`。

```sh
openwrt-plugin/scripts/build-lite-ipk.sh
```

输出：

```text
output/lite-ipk/homeproxy-gateway_<version>-1_all.ipk
```

安装或升级：

```sh
opkg install /tmp/upload.ipk
/etc/init.d/homeproxy-gateway restart
```

如果通过 LuCI 上传安装遇到浏览器 XHR 中断，建议改用 SSH：

```sh
scp output/lite-ipk/homeproxy-gateway_<version>-1_all.ipk root@router:/tmp/upload.ipk
ssh root@router 'opkg install /tmp/upload.ipk && /etc/init.d/homeproxy-gateway restart'
```

### 构建带私有 sing-box 的包

先下载 sing-box：

```sh
OUT_DIR="$PWD/output/dl" openwrt-plugin/scripts/fetch-sing-box.sh
```

再构建：

```sh
openwrt-plugin/scripts/build-combined-ipk.sh
```

输出：

```text
output/combined-ipk/homeproxy-gateway_<version>-<release>_x86_64.ipk
output/combined-ipk/homeproxy-gateway-<version>-r<release>.apk
```

该命令会并行保留旧的 IPK 产物，并生成供 ImmortalWrt 25 使用的 APK v3 包。APK
构建需要 `apk-tools` 3.x 和 `fakeroot`；若使用 ImmortalWrt SDK，请指定其宿主工具：

```sh
APK_BIN=/path/to/immortalwrt-sdk/staging_dir/host/bin/apk \
  FAKEROOT_BIN=/path/to/immortalwrt-sdk/staging_dir/host/bin/fakeroot \
  openwrt-plugin/scripts/build-combined-ipk.sh
```

在 ImmortalWrt 25 上安装本地 APK：

```sh
apk add --allow-untrusted /tmp/homeproxy-gateway-<version>-r<release>.apk
```

### 使用 SDK 构建

在有匹配 Kwrt/OpenWrt SDK 的机器上：

```sh
OUT_DIR="$PWD/output/dl" openwrt-plugin/scripts/fetch-sing-box.sh
SDK_DIR=/path/to/kwrt-sdk openwrt-plugin/scripts/build-in-sdk.sh
```

SDK 需要与目标固件的架构、libc 和内核依赖匹配。轻量 LuCI 包加私有二进制包通常更适合快速安装；SDK 构建适合要完整 feed 集成的场景。

### 离线包

下载常用 feed 依赖：

```sh
openwrt-plugin/scripts/download-feed-deps.sh
```

组装离线包目录：

```sh
openwrt-plugin/scripts/bundle-offline.sh
```

默认输出：

```text
output/kwrt-25.12.0-rc2-x86_64/
```

拷贝该目录到路由器后执行：

```sh
sh install.sh
```

### 资源和规则集

插件内置规则数据：

```text
china_ip4.txt
china_ip6.txt
china_list.txt
gfw_list.txt
geoip-cn.srs
geosite-cn.srs
geosite-noncn.srs
direct_list.txt
proxy_list.txt
```

默认资源存放在：

```text
/usr/share/homeproxy-gateway/default-resources/
```

首次安装时复制到：

```text
/etc/homeproxy-gateway/resources/
```

首次安装只补齐缺失文件，不覆盖用户已经修改的 `proxy_list.txt` 和 `direct_list.txt`。手动更新和定时更新会下载到临时目录，检查文件非空后再原子覆盖目标资源。

规则集配置保留在线 URL，因此后续可以手动或定时联网更新；但首次启动使用本地预置文件，不需要先访问远程 URL。

### DNS 语义

自定义路由模式里 DNS 分流按固定策略生成，避免兜底选项误改后破坏国内外解析：

| 位置 | 字段 | 实际用途 |
|---|---|---|
| DNS 设置 | 固定兜底为 `海外 DNS` | 客户端 DNS 查询未命中 DNS 规则时使用海外 DNS |
| 路由设置 | 固定出站解析为 `国内 DNS` | 代理节点、路由解析和出站拨号需要解析域名时使用国内 DNS，避免海外 DNS 通过代理出站时产生解析循环 |
| DNS 服务器 | `国内 DNS` / `海外 DNS` / 自建 DNS | 可被 DNS 规则和出站链路解析引用 |
| DNS 规则 | 规则列表 | 按域名、规则集、查询类型等选择 DNS 服务器或拒绝响应 |

国内域名 DNS 规则仍强制走 `国内 DNS`，海外域名规则走 `海外 DNS`，未命中的客户端 DNS 也走 `海外 DNS`。代理节点自身域名解析固定走 `国内 DNS`，避免 `海外 DNS` 需要代理出站、代理节点又需要先解析域名的循环。界面不再暴露兜底 DNS 和出站链路解析 DNS，防止和该策略冲突。

默认建议：

- IPv6 不稳定时关闭 IPv6，生成配置会强制 `ipv4_only`。
- `国内 DNS` 默认 `223.5.5.5`。
- `海外 DNS` 默认 `8.8.8.8`，建议通过代理节点出站。
- DNS 规则默认包含国内域名、海外域名和 HTTPS/SVCB 查询拒绝。

### 路由模式和防火墙链路

已按 `redirect_tproxy`、IPv4-only 基线验证五种模式：

| 模式 | DNS/dnsmasq 行为 | nft/firewall 行为 | sing-box 行为 |
|---|---|---|---|
| 大陆白名单 | DNS 全接管到 sing-box | 生成大陆 IP set；大陆 IP 直连；非大陆进入代理；拒绝 UDP 80/443 QUIC 回落 | 中国 geosite/geoip 直连，最终代理 |
| GFWList | GFWList 域名交给 sing-box，并写入 GFW nftset | 生成 GFW nftset；命中才代理；未命中直连；拒绝 UDP 80/443 QUIC 回落 | 最终代理，但透明入口只放行命中的目标 |
| 仅代理中国大陆 | 中国域名交给 sing-box | 生成大陆 IP set；大陆 IP 代理；非大陆直连 | 最终代理，但透明入口只放行大陆目标 |
| 全局 | DNS 全接管到 sing-box | 不生成大陆/GFW set；全部非本地流量进入代理链 | 最终代理 |
| 自定义路由 | DNS 全接管到 sing-box | 不生成模式专用 set；全部非本地流量进入 sing-box，由自定义规则决定 | 使用 routing nodes、routing rules、DNS rules 和兜底出站 |

手工 `proxy_list.txt` / `direct_list.txt` 在非自定义模式下会通过 dnsmasq 生成 nftset 命中，用于强制代理或强制直连。文件中的空行和注释会被过滤。

### 匹配效率

整体匹配链路按成本从低到高分层：

- IP 大段使用 nft interval set，内核侧匹配，适合 `china_ip4.txt` / `china_ip6.txt`。
- 大型规则集使用 sing-box `.srs` 二进制规则集，适合 geosite/geoip。
- 手工域名列表通过 dnsmasq 生成 `server=/domain/` 和 nftset 绑定，适合少量强制代理/直连域名。
- 自定义路由规则按顺序执行，建议把高命中、低成本、范围明确的规则放在前面。

已知可优化点：`proxy_mainland_china` 使用 `china_list.txt` 生成大量 dnsmasq 域名规则，重启 dnsmasq 时会有成本。当前实测可正常运行；如果后续继续优化，优先把超大域名列表迁移到 sing-box 二进制 rule-set，减少 dnsmasq 大量 `server=/domain/` 行。

### LAN 代理过滤

`Proxy filter mode` 控制是否接管 LAN 客户端：

- `No device restriction`：不限制设备，LAN 客户端按当前路由模式处理。
- `Proxy listed only`：只代理列出的 IP/MAC。
- `Proxy all except listed`：代理全部，排除列出的 IP/MAC。

如果你发现某个 App 被“莫名拦截”，优先检查：

- LAN 代理过滤；
- 手工代理/直连域名列表；
- DNS 劫持；
- UDP 80/443 QUIC reject；
- nft 目标 IP set 命中情况；
- sing-box 日志中的 DNS 和 outbound 错误。

### 升级

直接安装新包即可：

```sh
opkg install /tmp/upload.ipk
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
/etc/init.d/homeproxy-gateway restart
```

`/etc/config/homeproxy_gateway`、`direct_list.txt`、`proxy_list.txt` 是 conffile。升级时 opkg 会保留现有文件，并把新包中的版本保存为 `-opkg` 后缀，这是正常行为。

### 排错

查看服务状态：

```sh
/etc/init.d/homeproxy-gateway status
```

查看日志：

```sh
tail -n 120 /var/run/homeproxy-gateway/homeproxy-gateway.log
tail -n 120 /var/run/homeproxy-gateway/sing-box-c.log
```

查看生成的 sing-box 配置：

```sh
cat /var/run/homeproxy-gateway/sing-box-c.json
sing-box check --config /var/run/homeproxy-gateway/sing-box-c.json
```

查看防火墙和 dnsmasq 生成结果：

```sh
cat /var/run/homeproxy-gateway/fw4_post.nft
nft list ruleset | grep homeproxy_gateway
find /tmp -path '*dnsmasq-homeproxy-gateway.d*' -type f -maxdepth 6 -print
```

## English

The OpenWrt plugin edition is a LuCI application that can be installed directly on OpenWrt/Kwrt routers. It is derived from HomeProxy logic but renamed to HomeProxy Gateway, so it does not conflict with the original HomeProxy package name, UCI config, service script, LuCI menu, nftables chains, or resource directory.

Current lightweight package version: `1.0.81-1`.

### Purpose

- Provides `Services -> HomeProxy Gateway` in LuCI.
- Manages sing-box client/server, nodes, subscriptions, DNS, rule sets, and custom routing.
- Bundles default DNS servers, DNS rules, rule sets, and offline rule data.
- Seeds local rule data on first install without requiring network access during first startup.
- Downloads updates only during manual or scheduled update and atomically replaces files under `/etc/homeproxy-gateway/resources/`.
- Can be installed beside the original HomeProxy package. Gateway uses its own UCI config, service name, runtime directories, private sing-box binary, default ports, TUN name, routing table, fwmarks, dnsmasq include, and nft prefixes.

### Target Baseline

Primary target:

```text
Kwrt 25.12.0-rc2 01.12.2026 by Kiddin'
LuCI branch 27.005.68623~6984d4d
x86_64 / aarch64
```

The lightweight package does not embed the sing-box binary, but it depends on the Gateway private sing-box package so it does not reuse the original HomeProxy system sing-box:

```text
sing-box-homeproxy-gateway
firewall4
kmod-nft-tproxy
ucode-mod-digest
jsonfilter
wget-ssl
ca-bundle
```

### Runtime Names

| Item | Name |
|---|---|
| LuCI menu | `Services -> HomeProxy Gateway` |
| Package | `homeproxy-gateway` |
| UCI config | `/etc/config/homeproxy_gateway` |
| Service | `/etc/init.d/homeproxy-gateway` |
| Data directory | `/etc/homeproxy-gateway` |
| Runtime directory | `/var/run/homeproxy-gateway` |
| Default resources | `/usr/share/homeproxy-gateway/default-resources/` |
| nft prefix | `homeproxy_gateway_*` |

### Directory

```text
openwrt-plugin/
  luci-app-homeproxy-gateway/
  sing-box-homeproxy-gateway/
  scripts/
```

`luci-app-homeproxy-gateway/` is the main LuCI application.  
`sing-box-homeproxy-gateway/` is the Gateway-only sing-box package installed at `/usr/libexec/homeproxy-gateway/sing-box`.  
`scripts/` contains manual packaging, SDK packaging, dependency download, and offline bundle helpers; manual packages embed Gateway's own `homeproxy-gateway` / `homeproxy` translation files for both `zh-cn` and the `en` session language commonly used by this Kwrt build.

### Build Lightweight IPK

The lightweight LuCI package plus `sing-box-homeproxy-gateway` private binary package is recommended. The LuCI package itself does not bundle the sing-box binary, so it is smaller and less likely to fail during LuCI upload installation, while runtime does not reuse the original HomeProxy `/usr/bin/sing-box`.

```sh
openwrt-plugin/scripts/build-lite-ipk.sh
```

Output:

```text
output/lite-ipk/homeproxy-gateway_<version>-1_all.ipk
```

Install or upgrade:

```sh
opkg install /tmp/upload.ipk
/etc/init.d/homeproxy-gateway restart
```

If LuCI upload installation is interrupted by a browser XHR abort, use SSH instead:

```sh
scp output/lite-ipk/homeproxy-gateway_<version>-1_all.ipk root@router:/tmp/upload.ipk
ssh root@router 'opkg install /tmp/upload.ipk && /etc/init.d/homeproxy-gateway restart'
```

### Build With Private sing-box

Fetch sing-box first:

```sh
OUT_DIR="$PWD/output/dl" openwrt-plugin/scripts/fetch-sing-box.sh
```

Build:

```sh
openwrt-plugin/scripts/build-combined-ipk.sh
```

Output:

```text
output/combined-ipk/homeproxy-gateway_<version>-<release>_x86_64.ipk
output/combined-ipk/homeproxy-gateway-<version>-r<release>.apk
```

The same command keeps the legacy IPK and produces an APK v3 package for
ImmortalWrt 25. Building the APK requires `apk-tools` 3.x and `fakeroot`. With
an ImmortalWrt SDK, point to its host tools:

```sh
APK_BIN=/path/to/immortalwrt-sdk/staging_dir/host/bin/apk \
  FAKEROOT_BIN=/path/to/immortalwrt-sdk/staging_dir/host/bin/fakeroot \
  openwrt-plugin/scripts/build-combined-ipk.sh
```

Install the local APK on ImmortalWrt 25:

```sh
apk add --allow-untrusted /tmp/homeproxy-gateway-<version>-r<release>.apk
```

### Build With SDK

On a machine with a matching Kwrt/OpenWrt SDK:

```sh
OUT_DIR="$PWD/output/dl" openwrt-plugin/scripts/fetch-sing-box.sh
SDK_DIR=/path/to/kwrt-sdk openwrt-plugin/scripts/build-in-sdk.sh
```

The SDK must match the target firmware architecture, libc, and kernel dependency set. The lightweight LuCI package plus private binary package is usually better for quick installation; SDK builds are useful for full feed integration.

### Offline Bundle

Download common feed dependencies:

```sh
openwrt-plugin/scripts/download-feed-deps.sh
```

Assemble the offline bundle:

```sh
openwrt-plugin/scripts/bundle-offline.sh
```

Default output:

```text
output/kwrt-25.12.0-rc2-x86_64/
```

Copy the directory to the router and run:

```sh
sh install.sh
```

### Resources And Rule Sets

Bundled rule data:

```text
china_ip4.txt
china_ip6.txt
china_list.txt
gfw_list.txt
geoip-cn.srs
geosite-cn.srs
geosite-noncn.srs
direct_list.txt
proxy_list.txt
```

Default resources are installed under:

```text
/usr/share/homeproxy-gateway/default-resources/
```

They are copied to:

```text
/etc/homeproxy-gateway/resources/
```

On first install, only missing files are copied. User-modified `proxy_list.txt` and `direct_list.txt` are not overwritten. Manual and scheduled updates download into a temporary directory, verify non-empty files, and atomically replace target resources.

Rule-set entries keep their remote URLs, so they can be manually or periodically updated later. First startup uses the bundled local files and does not need to fetch remote URLs.

### DNS Semantics

Custom routing mode now uses a fixed DNS routing policy to prevent fallback choices from breaking China/non-China resolution:

| Location | Field | Actual purpose |
|---|---|---|
| DNS Settings | fallback fixed to `Remote DNS` | Uses remote DNS when a client DNS query does not match any DNS rule |
| Routing Settings | outbound resolver fixed to `China DNS` | Uses China DNS when proxy nodes, route resolving, or outbound dialing need domain resolution, avoiding a bootstrap loop when remote DNS itself detours through the proxy |
| DNS Servers | `China DNS` / `Remote DNS` / custom DNS | DNS servers referenced by DNS rules or outbound-link resolving |
| DNS Rules | rule list | Select DNS servers or reject responses by domain, rule set, query type, and other fields |

China-domain DNS rules still force `China DNS`; non-China-domain rules use `Remote DNS`; unmatched client DNS queries also fall back to `Remote DNS`. Proxy node domain resolving is fixed to `China DNS` to avoid a loop where `Remote DNS` needs the proxy while the proxy domain still needs DNS. The fallback DNS and outbound-link resolver DNS selectors are hidden to avoid conflicting with this policy.

Recommended defaults:

- Disable IPv6 if the network is unstable; generated config will force `ipv4_only`.
- `China DNS` defaults to `223.5.5.5`.
- `Remote DNS` defaults to `8.8.8.8` and should usually be reached through the proxy outbound.
- Default DNS rules include China domains, non-China domains, and HTTPS/SVCB query rejection.

### Routing Modes And Firewall Chain

The five modes have been validated on the `redirect_tproxy`, IPv4-only baseline:

| Mode | DNS/dnsmasq behavior | nft/firewall behavior | sing-box behavior |
|---|---|---|---|
| Bypass mainland China | all DNS queries are redirected to sing-box | creates mainland IP set; mainland IP goes direct; non-mainland goes proxy; rejects UDP 80/443 QUIC fallback | China geosite/geoip goes direct, final goes proxy |
| GFWList | GFWList domains go to sing-box and populate the GFW nftset | creates GFW nftset; matched targets go proxy; unmatched targets go direct; rejects UDP 80/443 QUIC fallback | final is proxy, but transparent entry only passes matched targets |
| Only proxy mainland China | China domains go to sing-box | creates mainland IP set; mainland IP goes proxy; non-mainland goes direct | final is proxy, but transparent entry only passes mainland targets |
| Global | all DNS queries are redirected to sing-box | no mainland/GFW mode set; all non-local traffic enters proxy chain | final goes proxy |
| Custom | all DNS queries are redirected to sing-box | no mode-specific set; all non-local traffic enters sing-box and is decided by custom rules | uses routing nodes, routing rules, DNS rules, and fallback outbound |

In non-custom modes, manual `proxy_list.txt` and `direct_list.txt` are converted by dnsmasq into nftset hits for forced proxy or forced direct behavior. Empty lines and comments are filtered.

### Matching Efficiency

The matching chain is layered by cost:

- Large IP ranges use nft interval sets and are matched in the kernel. This is suitable for `china_ip4.txt` and `china_ip6.txt`.
- Large rule sets use sing-box binary `.srs` rule sets. This is suitable for geosite/geoip.
- Manual domain lists use dnsmasq `server=/domain/` plus nftset binding. This is suitable for small forced-proxy or forced-direct lists.
- Custom routing rules are evaluated in order, so high-hit, low-cost, precise rules should be placed earlier.

Known optimization opportunity: `proxy_mainland_china` currently uses `china_list.txt` to generate many dnsmasq domain rules, which has a restart-time cost for dnsmasq. It is validated to run correctly. Future optimization should move oversized domain lists to sing-box binary rule sets to reduce large dnsmasq `server=/domain/` output.

### LAN Proxy Filter

`Proxy filter mode` controls whether LAN clients are transparently proxied:

- `No device restriction`: no device restriction; LAN clients follow the selected routing mode.
- `Proxy listed only`: proxy only listed IP/MAC clients.
- `Proxy all except listed`: proxy all clients except listed IP/MAC clients.

If an app appears to be unexpectedly blocked, check:

- LAN proxy filtering;
- manual proxy/direct domain lists;
- DNS hijacking;
- UDP 80/443 QUIC reject rules;
- nft target IP set hits;
- DNS and outbound errors in sing-box logs.

### Upgrade

Install the new package directly:

```sh
opkg install /tmp/upload.ipk
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
/etc/init.d/homeproxy-gateway restart
```

`/etc/config/homeproxy_gateway`, `direct_list.txt`, and `proxy_list.txt` are conffiles. During upgrade, opkg keeps existing files and stores the package copy with an `-opkg` suffix. This is expected.

### Troubleshooting

Service status:

```sh
/etc/init.d/homeproxy-gateway status
```

Logs:

```sh
tail -n 120 /var/run/homeproxy-gateway/homeproxy-gateway.log
tail -n 120 /var/run/homeproxy-gateway/sing-box-c.log
```

Generated sing-box client config:

```sh
cat /var/run/homeproxy-gateway/sing-box-c.json
sing-box check --config /var/run/homeproxy-gateway/sing-box-c.json
```

Generated firewall and dnsmasq output:

```sh
cat /var/run/homeproxy-gateway/fw4_post.nft
nft list ruleset | grep homeproxy_gateway
find /tmp -path '*dnsmasq-homeproxy-gateway.d*' -type f -maxdepth 6 -print
```
