# SPDX-License-Identifier: GPL-2.0-only
#
# Copyright (C) 2022-2024 ImmortalWrt.org

include $(TOPDIR)/rules.mk

LUCI_TITLE:=HomeProxy Gateway for Kwrt 25.12
LUCI_DEPENDS:= \
	+sing-box-homeproxy-gateway \
	+firewall4 \
	+kmod-nft-tproxy \
	+ucode-mod-digest \
	+curl \
	+jsonfilter \
	+wget-ssl \
	+ca-bundle

define Package/luci-app-homeproxy-gateway/conffiles
/etc/config/homeproxy_gateway
/etc/homeproxy-gateway/resources/direct_list.txt
/etc/homeproxy-gateway/resources/proxy_list.txt
endef

include ../../luci.mk

# call BuildPackage - OpenWrt buildroot signature
