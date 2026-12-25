#!/bin/sh

set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP="$ROOT/luci-app-tailscale-magicdns"
SYNC="$APP/root/usr/sbin/tailscale-magicdns-sync"
BIN="$ROOT/tests/mock-tailscale-magicdns/bin"
MOCK="$ROOT/tests/mock/bin"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

TAB=$(printf '\t')

export HOSTS_DIR="$TMP/hosts"
export ALIAS_FILE="$HOSTS_DIR/tailscale-magicdns-alias"
export STATUS_JSON="$TMP/status.json"

export TEST_LOG="$TMP/syslog"
export TEST_UCI_STATE="$TMP/uci.state"
export TEST_COMMITS="$TMP/commits"
export TEST_RELOAD_LOG="$TMP/reloads"
export DNSMASQ_INIT="$BIN/fake-dnsmasq"
export PATH="$BIN:$MOCK:$PATH"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

assert_eq() {
	[ "$1" = "$2" ] || fail "$3: expected '$2', got '$1'"
}

reset_state() {
	: > "$TEST_UCI_STATE"
	: > "$TEST_COMMITS"
	: > "$TEST_RELOAD_LOG"
	: > "$TEST_LOG"
	uci_line tailscale-magicdns.settings.enabled 1
	uci_line tailscale-magicdns.settings.add_search_domain 1
	uci_line tailscale-magicdns.settings.interval 300
	uci_line 'dhcp.@dnsmasq[0].server' '/corp.example/192.168.1.2'
	uci_line 'dhcp.@dnsmasq[0].rebind_domain' 'yu1998.online'
	uci_line 'dhcp.@dnsmasq[0].local' '/lan/'
	uci_line 'dhcp.@dnsmasq[0].localservice' '1'
	uci_line dhcp.lan.dhcp_option '6,192.168.1.1'
	uci_line dhcp.lan.dhcp_option '3,192.168.1.1'
}

uci_get_key() {
	awk -F "$TAB" -v k="$1" '$1 == k { print $2; exit }' "$TEST_UCI_STATE"
}

uci_line() {
	printf '%s%s%s\n' "$1" "$TAB" "$2" >> "$TEST_UCI_STATE"
}

uci_replace() {
	awk -F "$TAB" -v k="$1" '$1 != k' "$TEST_UCI_STATE" > "$TEST_UCI_STATE.tmp"
	printf '%s%s%s\n' "$1" "$TAB" "$2" >> "$TEST_UCI_STATE.tmp"
	mv "$TEST_UCI_STATE.tmp" "$TEST_UCI_STATE"
}

uci_count() {
	awk -F "$TAB" -v k="$1" -v v="$2" '
		$1 == k && $2 == v { n++ }
		END { print n + 0 }
	' "$TEST_UCI_STATE"
}

uci_ts_count() {
	awk -F "$TAB" -v k="$1" -v p="$2" '
		$1 == k && $2 ~ p { n++ }
		END { print n + 0 }
	' "$TEST_UCI_STATE"
}

line_count() {
	awk 'END { print NR + 0 }' "$1"
}

set_suffix() {
	export TEST_TAILSCALE_JSON='{"BackendState":"Running","MagicDNSSuffix":"'"$1"'","Self":{"DNSName":"wrt.'"$1"'."}}'
}

run_sync() {
	rc=0
	sh "$SYNC" "$@" || rc=$?
	return "$rc"
}

last_log() {
	tail -n 1 "$TEST_LOG"
}

assert_log() {
	last_log | grep -q "$1" || fail "log does not contain '$1': $(last_log)"
}

# --- fresh sync -----------------------------------------------------------
reset_state
set_suffix tail5abfcb.ts.net
run_sync
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/tail5abfcb.ts.net/100.100.100.100')" 1 "server rule"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/corp.example/192.168.1.2')" 1 "unrelated server kept"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].rebind_domain' 'tail5abfcb.ts.net')" 1 "rebind domain"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].rebind_domain' 'yu1998.online')" 1 "unrelated rebind kept"
assert_eq "$(uci_count dhcp.lan.dhcp_option '119,tail5abfcb.ts.net')" 1 "search domain"
assert_eq "$(uci_count dhcp.lan.dhcp_option '6,192.168.1.1')" 1 "unrelated dhcp option kept"
assert_eq "$(uci_count dhcp.lan.dhcp_option '3,192.168.1.1')" 1 "unrelated dhcp option kept"
assert_eq "$(line_count "$TEST_COMMITS")" 1 "commit count after fresh sync"
assert_eq "$(grep -c '^dhcp$' "$TEST_COMMITS" || true)" 1 "committed dhcp"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 1 "dnsmasq reload count"
grep -q '^reload$' "$TEST_RELOAD_LOG" || fail "dnsmasq was not reloaded"
assert_log 'synced to dnsmasq'

# --- idempotent ----------------------------------------------------------
run_sync
assert_eq "$(line_count "$TEST_COMMITS")" 1 "no extra commit when in sync"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 1 "no extra reload when in sync"
assert_eq "$(uci_ts_count 'dhcp.@dnsmasq[0].server' '[.]ts[.]net')" 1 "single server rule"
assert_eq "$(uci_ts_count 'dhcp.@dnsmasq[0].rebind_domain' '[.]ts[.]net')" 1 "single rebind entry"
assert_eq "$(uci_ts_count dhcp.lan.dhcp_option '119,.*[.]ts[.]net')" 1 "single search domain"
assert_log 'already in sync'

# --- tailnet rename ------------------------------------------------------
set_suffix other-net.ts.net
run_sync
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/tail5abfcb.ts.net/100.100.100.100')" 0 "old server removed"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/other-net.ts.net/100.100.100.100')" 1 "new server added"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].rebind_domain' 'tail5abfcb.ts.net')" 0 "old rebind removed"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].rebind_domain' 'other-net.ts.net')" 1 "new rebind added"
assert_eq "$(uci_count dhcp.lan.dhcp_option '119,tail5abfcb.ts.net')" 0 "old search domain removed"
assert_eq "$(uci_count dhcp.lan.dhcp_option '119,other-net.ts.net')" 1 "new search domain added"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/corp.example/192.168.1.2')" 1 "unrelated server survives rename"
assert_eq "$(line_count "$TEST_COMMITS")" 2 "commit count after rename"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 2 "reload count after rename"
assert_log 'synced to dnsmasq'

# --- search domain disabled ---------------------------------------------
uci_replace tailscale-magicdns.settings.add_search_domain 0
set_suffix third-net.ts.net
run_sync
assert_eq "$(uci_ts_count dhcp.lan.dhcp_option '119,.*[.]ts[.]net')" 0 "all ts.net search domains removed"
assert_eq "$(uci_count dhcp.lan.dhcp_option '6,192.168.1.1')" 1 "other dhcp options kept"
assert_eq "$(uci_count dhcp.lan.dhcp_option '3,192.168.1.1')" 1 "other dhcp options kept"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/third-net.ts.net/100.100.100.100')" 1 "server still synced"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].rebind_domain' 'third-net.ts.net')" 1 "rebind still synced"
assert_eq "$(line_count "$TEST_COMMITS")" 3 "commit count with search disabled"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 3 "reload count with search disabled"

uci_replace tailscale-magicdns.settings.add_search_domain 1
run_sync
assert_eq "$(uci_count dhcp.lan.dhcp_option '119,third-net.ts.net')" 1 "search domain re-enabled"
assert_eq "$(line_count "$TEST_COMMITS")" 4 "commit count after re-enable"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 4 "reload count after re-enable"

# --- disabled: plain run leaves dnsmasq alone, --force still syncs -------
uci_replace tailscale-magicdns.settings.enabled 0
set_suffix fourth-net.ts.net
run_sync
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/third-net.ts.net/100.100.100.100')" 1 "disabled run keeps state"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/fourth-net.ts.net/100.100.100.100')" 0 "disabled run skips sync"
assert_eq "$(line_count "$TEST_COMMITS")" 4 "disabled run does not commit"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 4 "disabled run does not reload"
assert_log 'disabled'

run_sync --force
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/fourth-net.ts.net/100.100.100.100')" 1 "--force syncs while disabled"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/third-net.ts.net/100.100.100.100')" 0 "--force removes stale entry"
assert_eq "$(line_count "$TEST_COMMITS")" 5 "--force commits"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 5 "--force reloads"

# --- tailscale unavailable ----------------------------------------------
reset_state
unset TEST_TAILSCALE_JSON || true
rc=0
run_sync || rc=$?
assert_eq "$rc" 1 "missing tailscale must fail"
assert_eq "$(uci_ts_count 'dhcp.@dnsmasq[0].server' '[.]ts[.]net')" 0 "no changes when tailscale is down"
assert_eq "$(line_count "$TEST_COMMITS")" 0 "no commit when tailscale is down"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 0 "no reload when tailscale is down"
assert_log 'unavailable'

# --- invalid suffix ------------------------------------------------------
reset_state
set_suffix evil.example.com
rc=0
run_sync || rc=$?
assert_eq "$rc" 1 "non ts.net suffix must fail"
assert_eq "$(uci_ts_count 'dhcp.@dnsmasq[0].server' '[.]ts[.]net')" 0 "invalid suffix is not applied"
assert_eq "$(uci_ts_count 'dhcp.@dnsmasq[0].rebind_domain' 'evil')" 0 "invalid rebind is not applied"
assert_eq "$(line_count "$TEST_COMMITS")" 0 "no commit for invalid suffix"
grep -q 'ignoring invalid MagicDNS suffix' "$TEST_LOG" || fail "invalid suffix was not logged"

# --- empty suffix --------------------------------------------------------
reset_state
export TEST_TAILSCALE_JSON='{"BackendState":"Running","MagicDNSSuffix":""}'
rc=0
run_sync || rc=$?
assert_eq "$rc" 1 "empty suffix must fail"
assert_eq "$(line_count "$TEST_COMMITS")" 0 "no commit for empty suffix"

# --- trailing dot is normalised -----------------------------------------
reset_state
set_suffix tail5abfcb.ts.net.
run_sync
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/tail5abfcb.ts.net/100.100.100.100')" 1 "trailing dot normalised"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].rebind_domain' 'tail5abfcb.ts.net.')" 0 "no trailing dot in rebind"

# --- alias domain --------------------------------------------------------
reset_state
mkdir -p "$HOSTS_DIR"
rm -f "$ALIAS_FILE"
uci_line tailscale-magicdns.settings.alias_domain home
export TEST_TAILSCALE_JSON='{"BackendState":"Running","MagicDNSSuffix":"tail5abfcb.ts.net","Self":{"DNSName":"wrt.tail5abfcb.ts.net.","TailscaleIPs":["100.123.105.63"]},"Peer":[{"DNSName":"oracle.tail5abfcb.ts.net.","TailscaleIPs":["100.89.146.105"]},{"DNSName":"iphone-14-pro.tail5abfcb.ts.net.","TailscaleIPs":["100.110.134.68"]},{"DNSName":"bad_name.tail5abfcb.ts.net.","TailscaleIPs":["100.1.2.3"]},{"DNSName":"nope.tail5abfcb.ts.net.","TailscaleIPs":["192.168.1.9"]}]}'
run_sync
[ -f "$ALIAS_FILE" ] || fail "alias hosts file was not written"
grep -qx '100.89.146.105 oracle.home' "$ALIAS_FILE" || fail "oracle.home record missing"
grep -qx '100.110.134.68 iphone-14-pro.home' "$ALIAS_FILE" || fail "hyphenated record missing"
grep -qx '100.123.105.63 wrt.home' "$ALIAS_FILE" || fail "router self record missing"
grep -q 'bad_name' "$ALIAS_FILE" && fail "invalid host name was written"
grep -q '192.168.1.9' "$ALIAS_FILE" && fail "non-tailscale address was written"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].local' '/home/')" 1 "alias domain marked local"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].local' '/lan/')" 1 "unrelated local domain kept"
assert_eq "$(uci_get_key 'dhcp.@dnsmasq[0].localservice')" 0 "local-service disabled for tailnet queries"
assert_eq "$(uci_get_key 'tailscale-magicdns.state.localservice_prev')" 1 "previous localservice remembered"
assert_eq "$(uci_get_key 'tailscale-magicdns.state.managed_local')" '/home/' "managed local entry remembered"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].server' '/corp.example/192.168.1.2')" 1 "unrelated server kept"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 1 "one reload for a run that changes everything"
assert_eq "$(grep -c '^tailscale-magicdns$' "$TEST_COMMITS" || true)" 1 "state change committed"

run_sync
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 1 "no reload while alias state is stable"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].local' '/home/')" 1 "local entry not duplicated"
assert_eq "$(grep -c '^dhcp$' "$TEST_COMMITS" || true)" 2 "no extra dhcp commit when stable"

export TEST_TAILSCALE_JSON='{"BackendState":"Running","MagicDNSSuffix":"tail5abfcb.ts.net","Self":{"DNSName":"wrt.tail5abfcb.ts.net.","TailscaleIPs":["100.123.105.63"]},"Peer":[{"DNSName":"oracle.tail5abfcb.ts.net.","TailscaleIPs":["100.99.9.9"]}]}'
run_sync
grep -qx '100.99.9.9 oracle.home' "$ALIAS_FILE" || fail "changed peer address not updated"
grep -q 'iphone' "$ALIAS_FILE" && fail "stale peer record kept"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 2 "reload after alias change"

# a second router publishes the same tailnet roster, so both answer alike
uci_replace tailscale-magicdns.settings.alias_domain lan
run_sync
grep -qx '100.99.9.9 oracle.lan' "$ALIAS_FILE" || fail "renamed alias domain not applied"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].local' '/home/')" 0 "old local domain removed"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].local' '/lan/')" 1 "existing local domain reused, not duplicated"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 3 "reload after alias domain change"

uci_replace tailscale-magicdns.settings.alias_domain ''
run_sync
[ -e "$ALIAS_FILE" ] && fail "alias file not removed when the domain is cleared"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].local' '/lan/')" 1 "hand-written local domain kept"
assert_eq "$(uci_get_key 'dhcp.@dnsmasq[0].localservice')" 1 "localservice restored"
assert_eq "$(uci_get_key 'tailscale-magicdns.state.localservice_managed')" '' "localservice ownership cleared"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 4 "reload after clearing the alias domain"

uci_replace tailscale-magicdns.settings.alias_domain 'Bad_Domain'
run_sync
[ -e "$ALIAS_FILE" ] && fail "invalid alias domain must not create records"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 4 "no reload for an invalid alias domain"
assert_eq "$(ls "$HOSTS_DIR"/.tsmd-* 2>/dev/null | wc -l | tr -d ' ')" 0 "temporary files cleaned up"

# --- tailnet queries can be turned off without losing the alias records --
uci_replace tailscale-magicdns.settings.alias_domain home
uci_replace tailscale-magicdns.settings.accept_tailnet_queries 0
run_sync
grep -qx '100.99.9.9 oracle.home' "$ALIAS_FILE" || fail "alias records missing with tailnet queries off"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].local' '/home/')" 1 "local domain still declared"
assert_eq "$(uci_get_key 'dhcp.@dnsmasq[0].localservice')" 1 "localservice untouched when option is off"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 5 "reload after enabling the alias domain"

uci_replace tailscale-magicdns.settings.accept_tailnet_queries 1
run_sync
assert_eq "$(uci_get_key 'dhcp.@dnsmasq[0].localservice')" 0 "localservice relaxed when option is on"
assert_eq "$(uci_get_key 'tailscale-magicdns.state.localservice_prev')" 1 "original localservice remembered"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 6 "reload after turning tailnet queries on"

# --- cleanup on uninstall ------------------------------------------------
run_sync --cleanup
[ -e "$ALIAS_FILE" ] && fail "cleanup left the alias file behind"
assert_eq "$(uci_count 'dhcp.@dnsmasq[0].local' '/home/')" 0 "cleanup removed the local domain"
assert_eq "$(uci_get_key 'dhcp.@dnsmasq[0].localservice')" 1 "cleanup restored localservice"
assert_eq "$(line_count "$TEST_RELOAD_LOG")" 7 "cleanup reloads dnsmasq once"

# --- syntax / JSON validation -------------------------------------------
sh -n "$SYNC"
sh -n "$APP/root/etc/init.d/tailscale-magicdns"
sh -n "$APP/root/etc/hotplug.d/iface/95-tailscale-magicdns"
python3 -m json.tool "$APP/root/usr/share/luci/menu.d/luci-app-tailscale-magicdns.json" >/dev/null
python3 -m json.tool "$APP/root/usr/share/rpcd/acl.d/luci-app-tailscale-magicdns.json" >/dev/null

# --- translations -------------------------------------------------------
python3 "$ROOT/tools/mk-lmo.py" "$APP/po/zh_Hans/tailscale-magicdns.po" \
	"$TMP/app.zh-cn.lmo" >/dev/null
python3 - "$ROOT/tools/mk-lmo.py" \
	"$APP/htdocs/luci-static/resources/view/tailscale-magicdns.js" \
	"$APP/po/zh_Hans/tailscale-magicdns.po" <<'EOF'
import importlib.util, re, struct, sys

tool, view, po = sys.argv[1:4]
spec = importlib.util.spec_from_file_location('mklmo', tool)
mk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mk)

entries = mk.parse_po(po)
catalog = dict(entries)
if not entries:
	sys.exit('po file parsed to no entries')

src = open(view, encoding='utf-8').read()
used = {mk.unquote(m) for m in re.findall(r"_\(\s*'((?:[^'\\]|\\.)*)'", src)}
missing = sorted(s for s in used if s not in catalog)
if missing:
	sys.exit('missing translations:\n  ' + '\n  '.join(missing))

lmo = mk.build(entries)
offset = struct.unpack('>I', lmo[-4:])[0]
if (len(lmo) - 4 - offset) % 16:
	sys.exit('index is not a multiple of 16 bytes')
hashes = {struct.unpack('>I', lmo[i:i + 4])[0]
	for i in range(offset, len(lmo) - 4, 16)}
missing_hash = [k for k in catalog if mk.sfh(k.encode()) not in hashes]
if missing_hash:
	sys.exit('index misses keys: %r' % missing_hash[:3])
print('translations ok: %d strings' % len(entries))
EOF

echo "tailscale-magicdns tests passed"
