#
# Tailscale MagicDNS - keep dnsmasq in sync with the tailnet DNS suffix.
#
include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI Tailscale MagicDNS
LUCI_DESCRIPTION:=Keeps dnsmasq in sync with the current Tailscale MagicDNS suffix so LAN clients can resolve tailnet names.
PKG_DESCRIPTION:=$(LUCI_DESCRIPTION)
PKG_MAINTAINER:=yuzl1
PKG_VERSION:=1.0.0
PKG_RELEASE:=8

LUCI_DEPENDS:=+tailscale +jsonfilter +luci-base +rpcd-mod-ucode \
	+ucode +ucode-mod-fs +ucode-mod-uci +ucode-mod-ubus
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk
