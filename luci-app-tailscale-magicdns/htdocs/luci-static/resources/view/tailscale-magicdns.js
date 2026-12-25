'use strict';
'require view';
'require form';
'require rpc';
'require uci';
'require ui';
'require poll';

const callStatus = rpc.declare({ object: 'tailscale-magicdns', method: 'status' });
const callSync = rpc.declare({ object: 'tailscale-magicdns', method: 'sync' });

let map;

function listText(items) {
	return (items && items.length) ? items.join('\n') : '-';
}

function syncNow() {
	return callSync().then(function(res) {
		if (res && res.ok) {
			ui.addNotification(null,
				E('p', {}, _('dnsmasq configuration synchronized.')), 'info');
		}
		else {
			ui.addNotification(null, E('p', {},
				(res && res.error) || _('Synchronization failed.')), 'error');
		}
		return refreshStatus();
	}).catch(function(err) {
		ui.addNotification(null, E('p', {},
			_('Synchronization failed: %s').format(err && err.message || err)), 'error');
	});
}

function stateText(state) {
	switch (state) {
	case 'Running':       return _('running');
	case 'Starting':      return _('starting');
	case 'Stopped':       return _('stopped');
	case 'NeedsLogin':    return _('needs login');
	case 'NeedsMachineAuth': return _('needs approval');
	case 'NoState':
	case '':              return _('not connected');
	default:              return state || _('unavailable');
	}
}

function renderStatus(status) {
	status = status || {};

	const suffix = status.suffix || '';
	const fqdn = status.fqdn || '';
	const verified = !!status.verified;
	const color = verified ? 'green' : '#c00';

	return E('div', {}, [
		E('p', {}, [
			E('strong', {}, _('Tailscale state') + ': '),
			stateText(status.backend_state)
		]),
		E('p', {}, [
			E('strong', {}, _('MagicDNS suffix') + ': '),
			suffix ? E('code', {}, suffix) : _('not detected')
		]),
		E('p', {}, [
			E('strong', {}, _('Router FQDN') + ': '),
			fqdn ? E('code', {}, fqdn) : '-'
		]),
		E('p', {}, [
			E('strong', {}, _('dnsmasq') + ': '),
			E('strong', { 'style': 'color:' + color },
				verified ? _('in sync') : _('not in sync'))
		]),
		E('p', {}, [
			E('strong', {}, _('Sync daemon') + ': '),
			(+status.interval === 0) ? _('polling disabled')
				: (status.sync_running ? _('running') : _('not running'))
		]),
		status.alias_domain ? E('p', {}, [
			E('strong', {}, _('Alias domain') + ': '),
			E('code', {}, status.alias_domain),
			' (' + (status.alias_records || 0) + ' ' + _('records') + ')'
		]) : '',
		status.alias_domain ? E('p', {}, [
			E('strong', {}, _('Tailnet DNS') + ': '),
			E('strong', { 'style': 'color:' + (status.dns_ready ? 'green' : '#c00') },
				status.dns_ready ? _('ready') : _('not ready'))
		]) : '',
		(status.alias_domain && status.tailnet_ip) ? E('p', {}, [
			_('In the Tailscale admin console, add nameserver %s with "Restrict to search domain" set to %s, then add %s to the search domains.')
				.format(status.tailnet_ip, status.alias_domain, status.alias_domain)
		]) : '',
		E('p', {}, [
			E('button', {
				'class': 'btn cbi-button cbi-button-action',
				'click': function(ev) {
					ev.preventDefault();
					return syncNow();
				}
			}, _('Sync now'))
		]),
		E('pre', { 'style': 'max-height:200px;overflow:auto;white-space:pre-wrap' },
			'server = ' + listText(status.ts_server) + '\n' +
			'rebind_domain = ' + listText(status.ts_rebind) + '\n' +
			'local = ' + listText(status.dhcp_local) + '\n' +
			'localservice = ' + (status.localservice || '-') + '\n' +
			'dhcp_option(119) = ' + listText(status.ts_search))
	]);
}

function refreshStatus() {
	return L.resolveDefault(callStatus(), {}).then(function(status) {
		const el = document.getElementById('tailscale_magicdns_status');
		if (el)
			el.replaceChildren(renderStatus(status));
	});
}

return view.extend({
	load: function() {
		return Promise.all([
			uci.load('tailscale-magicdns')
		]);
	},

	render: function() {
		let m, s, o;

		m = new form.Map('tailscale-magicdns', _('Tailscale MagicDNS'),
			_('Keeps dnsmasq pointed at Tailscale MagicDNS (100.100.100.100) and updates the tailnet domain automatically when it changes.'));

		s = m.section(form.NamedSection, 'settings', 'settings', _('MagicDNS sync'),
			_('Only *.ts.net entries in dnsmasq are managed; all other dnsmasq servers, rebind domains and DHCP options are left untouched.'));

		o = s.option(form.Flag, 'enabled', _('Automatic sync'),
			_('Watch the current MagicDNS suffix and update dnsmasq when it changes.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Flag, 'add_search_domain', _('Hand out search domain'),
			_('Advertise the suffix through DHCP option 119 so LAN clients can use short names such as "wrt". Clients need to renew their DHCP lease to pick it up.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'alias_domain', _('Simple domain for tailnet peers'),
			_('Publish every tailnet machine, including this router, in the local DNS under this domain: with "home", "oracle.home" resolves to the node\'s Tailscale address. Combined with a split-DNS entry in the Tailscale admin console this gives the whole tailnet a short domain of your own. Leave empty to disable.'));
		o.default = '';
		o.placeholder = 'home';
		o.rmempty = true;
		o.validate = function(section_id, value) {
			if (!value)
				return true;
			if (!/^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$/.test(value))
				return _('Enter a domain such as "lan" or "home.arpa" using lowercase letters, digits, hyphens and dots.');
			return true;
		};

		o = s.option(form.Flag, 'accept_tailnet_queries', _('Answer DNS queries from the tailnet'),
			_('Serve the alias domain to other Tailscale devices and to routed subnets: adds "local=/<domain>/" to dnsmasq and turns off its local-service restriction, which would otherwise drop every query coming from tailscale0. The previous setting is restored when the domain is cleared or this option is turned off.'));
		o.default = '1';
		o.rmempty = false;
		o.depends('alias_domain', '!');

		o = s.option(form.Value, 'interval', _('Check interval (seconds)'),
			_('How often the background service checks the MagicDNS suffix (30 - 86400 seconds). Enter 0 to stop the background process: interface events and the "Sync now" button keep working, and the router then uses no memory for polling.'));
		o.default = '300';
		o.datatype = 'uinteger';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			const n = +value;
			if (!isFinite(n) || (n !== 0 && (n < 30 || n > 86400)))
				return _('Enter 0 to disable polling, or a value between 30 and 86400 seconds.');
			return true;
		};

		o = s.option(form.DummyValue, '_status', _('Status'));
		o.rawhtml = true;
		o.render = function() {
			return E('div', { 'class': 'cbi-value-field', 'id': 'tailscale_magicdns_status' },
				E('em', {}, _('Collecting data ...')));
		};

		map = m;
		const rendered = m.render();

		window.setTimeout(refreshStatus, 200);
		poll.add(refreshStatus, 30);

		return rendered;
	},

	handleSaveApply: function(ev, mode) {
		return map.save().then(function() {
			return ui.changes.apply(mode == '0');
		}).then(function() {
			return syncNow();
		}).catch(function(err) {
			ui.addNotification(null, E('p', {},
				_('Failed to apply: %s').format(err && err.message || err)), 'error');
		});
	},

	handleSave: function(ev, mode) {
		return map.save().then(function() {
			return ui.changes.apply(false);
		}).then(function() {
			return syncNow();
		}).catch(function(err) {
			ui.addNotification(null, E('p', {},
				_('Failed to apply: %s').format(err && err.message || err)), 'error');
		});
	},

	handleReset: null
});
