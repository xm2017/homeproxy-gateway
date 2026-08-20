# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk

PKG_NAME:=sing-box-homeproxy-gateway
PKG_VERSION:=1.13.14
PKG_RELEASE:=1
PKG_LICENSE:=GPL-3.0-or-later

include $(INCLUDE_DIR)/package.mk

define Package/sing-box-homeproxy-gateway
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Private sing-box binary for HomeProxy Gateway
  DEPENDS:=+ca-bundle
endef

define Package/sing-box-homeproxy-gateway/description
Private sing-box binary used by luci-app-homeproxy-gateway. It installs under
/usr/libexec/homeproxy-gateway and does not overwrite /usr/bin/sing-box.
endef

define Build/Compile
endef

define Package/sing-box-homeproxy-gateway/install
	$(INSTALL_DIR) $(1)/usr/libexec/homeproxy-gateway
	$(if $(SING_BOX_BINARY),$(INSTALL_BIN) $(SING_BOX_BINARY) $(1)/usr/libexec/homeproxy-gateway/sing-box,$(error SING_BOX_BINARY is required))
	$(if $(wildcard $(dir $(SING_BOX_BINARY))/libcronet.so),$(INSTALL_DATA) $(dir $(SING_BOX_BINARY))/libcronet.so $(1)/usr/libexec/homeproxy-gateway/libcronet.so)
endef

$(eval $(call BuildPackage,sing-box-homeproxy-gateway))
