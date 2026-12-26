#
# LuCI application for MediaTek PPE/WED hardware flow offloading.
#
# This is free software, licensed under the Apache License, Version 2.0.
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI support for hardware flow offloading (PPE/WED)
LUCI_DEPENDS:=+luci-base +kmod-nft-offload
LUCI_PKGARCH:=all

PKG_LICENSE:=Apache-2.0

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
