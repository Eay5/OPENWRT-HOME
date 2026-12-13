'use strict';
'require baseclass';
'require rpc';

var callPhysicalSensors = rpc.declare({
	object: 'physical-sensors',
	method: 'info'
});

function badge(text, bg, fg) {
	return E('span', {
		'style': 'display:inline-block;padding:1px 7px;margin:0 4px 2px 0;border-radius:4px;font-size:12px;font-weight:600;background:' + bg + ';color:' + (fg || '#fff')
	}, text);
}

function formatTemp(val) {
	if (!val || val === 'N/A')
		return badge('N/A', '#757575');
	var num = parseFloat(val);
	var bg = num >= 75 ? '#d32f2f' : (num >= 55 ? '#ed6c02' : '#2e7d32');
	return badge(val + ' °C', bg);
}

function svcBadge(name, up) {
	return badge((up === '1' ? '● ' : '○ ') + name, up === '1' ? '#2e7d32' : '#c62828');
}

return baseclass.extend({
	title: _('物理机实时状态仪表盘'),

	load: function() {
		return callPhysicalSensors().catch(function() { return {}; });
	},

	render: function(d) {
		if (!d || !d.cpu_temp)
			return null;

		var nicNodes = [];
		if (d.nics && d.nics !== 'N/A') {
			d.nics.split(',').forEach(function(item) {
				var isDown = item.indexOf('DOWN') !== -1;
				var is25g = item.indexOf('2500M') !== -1;
				var bg = isDown ? '#757575' : (is25g ? '#1565c0' : '#2e7d32');
				nicNodes.push(badge(item, bg));
			});
		}

		var rows = [
			[ _('宽带实时速率 (WAN)'), E('span', {}, [
				badge('↑ ' + (d.wan_ul_mbps || '0.0') + ' Mbps', '#0277bd'),
				badge('↓ ' + (d.wan_dl_mbps || '0.0') + ' Mbps', '#2e7d32')
			]) ],
			[ _('PCDN 实时上传 & CAKE 延迟'), E('span', {}, [
				badge('PCDN-1: ' + (d.pcdn1_mbps || '0.0') + ' Mbps', '#6a1b9a'),
				badge('PCDN-2: ' + (d.pcdn2_mbps || '0.0') + ' Mbps', '#6a1b9a'),
				badge('日常延迟: ' + (d.cake_delay || 'N/A'), '#00695c')
			]) ],
			[ _('本次开机累计流量'), E('span', {}, [
				badge('总上传 ' + (d.wan_ul_gb || '0') + ' GB', '#37474f'),
				badge('总下载 ' + (d.wan_dl_gb || '0') + ' GB', '#455a64'),
				badge('eth1: ' + (d.pcdn1_gb || '0') + ' GB', '#546e7a'),
				badge('eth2: ' + (d.pcdn2_gb || '0') + ' GB', '#546e7a')
			]) ],
			[ _('硬件温度与 CPU 频率'), E('span', {}, [
				'CPU ', formatTemp(d.cpu_temp),
				'NVMe ', formatTemp(d.nvme_temp),
				'主板/PCH ', formatTemp(d.board_temp), formatTemp(d.pch_temp),
				badge((d.cpu_freq_mhz || 'N/A') + ' MHz · ' + (d.cpu_governor || 'N/A'), '#455a64')
			]) ],
			[ _('6 网口实时协商速率'), E('span', {}, nicNodes) ],
			[ _('核心服务 & Conntrack'), E('span', {}, [
				svcBadge('AdGuardHome', d.svc_agh),
				svcBadge('SmartDNS', d.svc_sdns),
				svcBadge('CAKE', d.sqm_up),
				svcBadge('Lucky', d.svc_lucky),
				svcBadge('UPnP', d.svc_upnp),
				svcBadge('IRQ均衡', d.svc_irq),
				badge('连接数 ' + (d.ct_cur || '0') + ' / ' + (d.ct_max || '0'), '#37474f')
			]) ]
		];

		var table = E('table', { 'class': 'table' });
		for (var i = 0; i < rows.length; i++) {
			table.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '28%' }, rows[i][0]),
				E('td', { 'class': 'td left' }, rows[i][1])
			]));
		}
		return table;
	}
});
