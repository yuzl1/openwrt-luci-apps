#
# Tailscale MagicDNS - keep dnsmasq in sync with the tailnet DNS suffix.
#
include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI Tailscale MagicDNS
LUCI_DESCRIPTION:=Keeps dnsmasq in sync with the current Tailscale MagicDNS suffix so LAN clients can resolve tailnet names.
PKG_DESCRIPTION:=$(LUCI_DESCRIPTION)
PKG_MAINTAINER:=yuzl1
PKG_VERSION:=1.0.0
PKG_RELEASE:=12

LUCI_DEPENDS:=+tailscale +jsonfilter +luci-base +rpcd-mod-ucode \
	+ucode +ucode-mod-fs +ucode-mod-uci +ucode-mod-ubus
LUCI_PKGARCH:=all

# The sync script turns on dnsmasq's local=/<domain>/ zone and relaxes
# local-service; undo both before the files disappear.
define Package/luci-app-tailscale-magicdns/prerm
	[ -n "$${IPKG_INSTROOT}" ] || /usr/sbin/tailscale-magicdns-sync --cleanup >/dev/null 2>&1 || true
endef

include $(TOPDIR)/feeds/luci/luci.mk
