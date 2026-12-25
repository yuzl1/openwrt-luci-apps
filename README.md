# yuzl1 OpenWrt LuCI apps feed

English | [简体中文](README.zh-cn.md)

This repository is a small personal opkg feed for OpenWrt / ImmortalWrt 23.05.
It publishes the following packages:

| Package | Description |
| --- | --- |
| `luci-app-tailscale-community` | LuCI UI for the official `tailscale` package |
| `tailscale` | current upstream Tailscale daemon cross-built for the Redmi AX3000 ARMv7 target |
| `luci-app-ddns-lite` | standalone DNSPod DDNS updater with legacy Token and Tencent Cloud TC3 authentication |
| `luci-app-tailscale-magicdns` | keeps dnsmasq in sync with the current Tailscale MagicDNS suffix |

The `openwrt-25.12` branch additionally publishes these packages as an apk
feed for OpenWrt / ImmortalWrt 25.12 (`apk-tools` 3). `luci-app-tailscale-magicdns`
forwards the tailnet domain to Tailscale DNS (`100.100.100.100`) through
dnsmasq and follows the suffix automatically when the tailnet is renamed, so
LAN clients can resolve `wrt.<tailnet>.ts.net` and, after a DHCP lease renewal,
the short name `wrt`. It only manages `*.ts.net` entries in `/etc/config/dhcp`;
all other dnsmasq servers, rebind domains and DHCP options are left untouched.

The LuCI packages are architecture independent (`Architecture: all`); the
`tailscale` core is built for the Redmi AX3000 ARMv7 target. All packages are
published to the `gh-pages` branch, with a signed opkg feed for 23.05 and a
signed apk feed for 25.12.

The ARMv7 `tailscale` package depends on `iptables-nft`, `ip6tables-nft`, and
the conntrack/NAT kernel modules: upstream Tailscale does not build its native
nftables backend on 32-bit ARM, so it uses the iptables compatibility path
backed by nftables.

Backport of the OpenWrt `luci-app-tailscale-community` LuCI application so it
can be installed from opkg on 23.05 based firmware, including arm 32-bit
targets such as the Redmi AX3000 (RA81).

The application is pure LuCI JavaScript plus a ucode rpcd plugin, so it does
not depend on the kernel or CPU architecture.

## What it provides

* `LuCI -> VPN -> Tailscale` page: status, login/logout, settings, subnet
  routes
* ubus object `tailscale`
  (`get_status`, `get_settings`, `get_subroutes`, `do_login`, `do_logout`,
  `setup_firewall`)
* uci configuration in `/etc/config/tailscale`

## Requirements

* OpenWrt / ImmortalWrt 23.05
* `tailscale` (official package), `ip-full`, `luci-base`
* `rpcd-mod-ucode` plus `ucode`, `ucode-mod-fs`, `ucode-mod-uci`,
  `ucode-mod-ubus` (present in the default 23.05 feeds)

## Install

Either add this repository as a feed and build it with the SDK, or use the
prebuilt architecture independent package:

```sh
opkg install tailscale ip-full
opkg install luci-app-tailscale-community_1.0.2-1_all.ipk
```

Then open `http://<router>/cgi-bin/luci/admin/services/tailscale`.

### Install straight from the opkg feed

Every build publishes `Packages.gz` and the ipk to the `gh-pages` branch, so
the repository can be used as a normal package feed. See
[docs/opkg-feed.md](docs/opkg-feed.md) for the step by step instructions
(the whole setup can be done from the LuCI web interface).

Short version:

```sh
echo 'src/gz tailscale23 https://yuzl1.github.io/openwrt-luci-apps' \
	>> /etc/opkg/customfeeds.conf
sed -i 's/^option check_signature/# option check_signature/' /etc/opkg.conf
opkg update
opkg install luci-app-tailscale-community
```

The package depends on `tailscale`, `ip-full`, `luci-base`, `rpcd-mod-ucode`
and the ucode modules, so opkg pulls those in automatically. Afterwards the
app shows up in *LuCI -> Services -> Tailscale*.

### 25.12 (apk): MagicDNS sync app

The `openwrt-25.12` branch publishes a signed apk v3 index at
`25.12/<arch>/APKINDEX.tar.gz` on `gh-pages`, with the public key in the same
directory:

```sh
arch=$(. /etc/openwrt_release; echo "$DISTRIB_ARCH")
wget -O /etc/apk/keys/yuzl1-apk-25.12.pem \
	https://yuzl1.github.io/openwrt-luci-apps/25.12/yuzl1-apk-25.12.pem
echo "https://yuzl1.github.io/openwrt-luci-apps/25.12/$arch/APKINDEX.tar.gz" \
	>> /etc/apk/repositories.d/yuzl1.list
apk update
apk add luci-app-tailscale-magicdns
```

The app appears under *LuCI -> Services -> Tailscale MagicDNS*. It checks the
suffix every 60 seconds by default, and also when the Tailscale interface
comes back up; **Sync now** triggers it from the page. The post-install script
runs one sync and reloads dnsmasq. Only `*.ts.net` `server`, `rebind_domain`
and DHCP option 119 entries in `/etc/config/dhcp` are managed; everything else
is left as it is. If `tailscale` is not installed yet, `apk add` pulls it from
the enabled official feeds.

Since 1.0.0-r5 the package ships a Simplified Chinese catalog
(`tailscale-magicdns.zh-cn.lmo`) in `/usr/lib/lua/luci/i18n`; the page follows
the LuCI language and falls back to English.

The `*.ts.net` suffix comes from the Tailscale control plane and **cannot be
customised** — only node names can. **Simple domain for tailnet peers**
(`alias_domain`) gives the whole tailnet a short domain of your own: with
`home`, every machine in the tailnet — this router included — is published as
`<name>.home` pointing at its `100.x` address. The records are derived from
`tailscale status --json` on every router running the app, so two routers
converge on the same answers by themselves, with no router-to-router sync and
nothing to do by hand when the tailnet changes.

Records go to `/tmp/hosts/tailscale-magicdns-alias`, which dnsmasq re-reads on
SIGHUP (the same mechanism static leases use). Two dnsmasq options are managed
alongside them and restored afterwards:

* `local=/<domain>/` — answer the zone from local data only, never forward it.
* `localservice=0` — OpenWrt's default `local-service` silently drops every
  query that arrives from `tailscale0`, because that interface is a `/32`, so
  tailnet peers never count as a local subnet.

The previous `localservice` value is remembered and put back when the domain is
cleared, **Answer DNS queries from the tailnet** is turned off, or the package
is removed (`tailscale-magicdns-sync --cleanup`).

To make the domain work for every device, point the tailnet at the router once
in the Tailscale admin console (*DNS*):

1. *Nameservers → Add nameserver → Custom…* with the router's tailnet address,
   enable **Restrict to search domain** and enter the same domain;
2. add that domain under **Search domains**, so `ping oracle` works as well;
3. leave **Override local DNS** off — only the one domain is delegated to the
   router, all other lookups keep using the current resolver.

The status panel shows the address and domain to enter. Devices with MagicDNS
enabled then resolve those names from anywhere in the tailnet, while LAN
clients behind the router — and clients of routed subnets — keep resolving them
directly from dnsmasq.

Resource use: the only resident process is a busybox `sh` loop (about 1 MB RSS,
of which ~0.9 MB is code shared with every other busybox process — roughly
60 KB private), running one sync every 60 s at about 0.3–0.5 s of CPU time
(well under 1% of one core). The page
is browser-side JavaScript, and the ucode status module inside rpcd is only
loaded while the page is open. To give up polling entirely, set **Check
interval** to `0` (1.0.0-r6 and later): the background process syncs once and
exits, while interface events and the **Sync now** button keep working.

## Changing the Tailscale listen port

The *General Settings* tab has a **Listen Port** field (UDP, default
`41641`). Saving it writes `tailscale.settings.port` and restarts the
service when the value differs from the running one.

The same from the command line:

```sh
uci set tailscale.settings.port='41642'
uci commit tailscale
/etc/init.d/tailscale restart
```

Verify with `netstat -lnup | grep tailscaled`.

## Feed signing - install the public key

The `Packages` index is signed with usign, so the default OpenWrt behaviour
(`option check_signature` enabled) can stay on. The public key is **not**
secret and is shipped in this repository:
[`keys/776cc6b50a033ebf.pub`](keys/776cc6b50a033ebf.pub).

The key id is `776cc6b50a033ebf`, which is also the file name it must use
inside `/etc/opkg/keys/`.

### From your computer

```sh
scp -O keys/776cc6b50a033ebf.pub \
	root@192.168.1.1:/etc/opkg/keys/776cc6b50a033ebf
```

### Directly on the router

```sh
mkdir -p /etc/opkg/keys
cat > /etc/opkg/keys/776cc6b50a033ebf <<'EOF'
untrusted comment: yuzl1 openwrt-luci-apps feed
RWR3bMa1CgM+v2US9cs2lxNpCg9n+FDyBwZvTU/cm+CvZ3mfutaY9Rt+
EOF
```

### Verify

```sh
usign -F -p /etc/opkg/keys/776cc6b50a033ebf
# prints: 776cc6b50a033ebf
```

Once the key is in place, keep `option check_signature` enabled in
`/etc/opkg.conf` and `opkg update` will verify `Packages.sig`.

The matching **private** key is only used by the CI (repository secret
`USIGN_SECRET`). Keep a backup of it somewhere safe: it is needed to sign
future builds, and it must never be committed or shipped.

## DDNS Lite

`luci-app-ddns-lite` is now a standalone DNSPod client. It no longer generates
or depends on `ddns-scripts`, and its version sequence restarted at `1.0.0`.

* *Services -> DDNS Lite*: choose legacy DNSPod Token or Tencent Cloud
  SecretId/SecretKey authentication and set the check interval
* IPv4 and IPv6 are configured separately, each with one of four IP sources:
  logical interface (`network`), network device (`interface`), URL check
  (`web`) or a command (`script`)
* built-in IPv4 check URLs: `myip.ipip.net`, `ddns.oray.com/checkip`,
  `ip.3322.net`, `4.ipw.cn`, `v4.yinghualuo.cn/bejson`
* built-in IPv6 check URLs: `speed.neu6.edu.cn/getIP.php`, `v6.ident.me`,
  `6.ipw.cn`, `v6.yinghualuo.cn/bejson`
* the root zone is detected from the DNSPod account, so both
  `*.ipv4.example.com` and `ipv4.example.com` work without manually writing
  `host@zone`; an explicit `host@zone.tld` is also accepted
* an optional **Root domain** field lets you enter `example.com` directly and
  skip zone auto-detection entirely
* the updater calls `Record.List`, `Record.Create`, and `Record.Modify`
  directly and records failures in `logread -e ddns-lite`
* every run logs each configured domain together with its active address,
  including when the DNSPod value was already correct
* legacy DNSPod response code `10` is treated as an empty record list, allowing
  the first AAAA record to be created automatically
* `1.0.1` removes a locale-sensitive `tr [:upper:] [:lower:]` dependency that
  could corrupt lowercase domain names on BusyBox 1.36
* legacy Token mode needs only `curl` and `jsonfilter`; Tencent Cloud TC3 mode
  additionally requires `openssl-util` (`opkg install openssl-util`)
* upgrading from `1.7.x` removes only old `/etc/config/ddns` entries marked
  `managed_by ddns-lite`; manually created ddns-scripts entries are untouched

Because the independent implementation deliberately restarted at `1.0.0`,
opkg considers it older than `1.7.x`. After refreshing the feed, force this
one downgrade so the configuration is kept:

```sh
opkg update
opkg install --force-downgrade luci-app-ddns-lite
```

> `rpcd` is reloaded instead of restarted after an RPC-plugin update, so the
> current LuCI login session should remain valid.

## Rotating the feed signing key

Rotate the key if the private key is lost (a lost key cannot sign new
indexes any more) or if it may have leaked. The steps below keep existing
devices working while the switch happens.

### 1. Generate a new key pair

`usign` is available on the router (`opkg install usign`), any machine with
the tool works:

```sh
usign -G -s /tmp/feed.sec -p /tmp/feed.pub \
	-c "yuzl1 openwrt-luci-apps feed"
usign -F -p /tmp/feed.pub          # new key id, also the file name
```

### 2. Publish the new public key and secret

1. Add the new public key to the repository as `keys/<new-key-id>.pub`
   (the file name **is** the key id printed by `usign -F -p`).
2. Update the CI secret: *Settings -> Secrets and variables -> Actions ->
   `USIGN_SECRET` -> Update* and paste the new private key (both lines).

Do **not** delete the old `keys/<old-key-id>.pub` yet.

### 3. Add the new public key to every device first

Before the new signature is published, install the new public key on each
router while the old one is still present, so `opkg update` keeps working
in both cases:

```sh
scp -O keys/<new-key-id>.pub \
	root@192.168.1.1:/etc/opkg/keys/<new-key-id>
usign -F -p /etc/opkg/keys/<new-key-id>     # prints <new-key-id>
```

### 4. Publish a new signed index

Commit the new key file (or run the workflow manually). The CI signs
`Packages` with the new secret and publishes `Packages.sig`.

```sh
git add keys/<new-key-id>.pub && git commit -m "keys: rotate feed signing key"
git push
```

### 5. Verify, then drop the old key

On a device:

```sh
opkg update
```

If that passes, remove the old public key and the old `keys/*.pub` file:

```sh
rm -f /etc/opkg/keys/<old-key-id>      # on each device
git rm keys/<old-key-id>.pub          # in the repository
```

Make sure `option check_signature` is enabled in `/etc/opkg.conf` once the
signed index is published - devices that only trust the old key will reject
the new `Packages.sig`, which is why the new key is installed first.

## Building the package without the SDK

```sh
./build-ipk.sh
```

The result is written to `dist/`.

## Credits

Upstream application: <https://github.com/openwrt/luci/tree/master/applications/luci-app-tailscale-community>
(by Tokisaki-Galaxy). This repository only adapts the packaging for the 23.05
release and older ucode/LuCI versions.
