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
		return badge('未知', '#757575');
	var num = parseFloat(val);
	var bg = num >= 75 ? '#d32f2f' : (num >= 55 ? '#ed6c02' : '#2e7d32');
	return badge(val + ' °C', bg);
}

function formatDelay(val) {
	if (!val || val === 'N/A')
		return '未启用';
	if (val.slice(-2) === 'us') {
		var ms = (parseFloat(val) / 1000).toFixed(2);
		return ms + ' 毫秒 (' + val.replace('us', '微秒') + ')';
	}
	if (val.slice(-2) === 'ms')
		return val.replace('ms', ' 毫秒');
	return val;
}

function formatGov(gov) {
	if (gov === 'powersave') return '动态节能 (HWP)';
	if (gov === 'performance') return '满血性能';
	return gov || '未知';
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
				var label = isDown ? item.replace('DOWN', '未插线') : item;
				var bg = isDown ? '#757575' : (is25g ? '#1565c0' : '#2e7d32');
				nicNodes.push(badge(label, bg));
			});
		}

		var rows = [
			[ _('已稳定运行时长'), E('span', {}, [
				badge(d.uptime_cn || '未知', '#2e7d32'),
				badge('系统负载 ' + (d.load_avg || '未知'), '#455a64')
			]) ],
			[ _('宽带实时速率'), E('span', {}, [
				badge('上传 ' + (d.wan_ul_mbps || '0.0') + ' Mbps', '#0277bd'),
				badge('下载 ' + (d.wan_dl_mbps || '0.0') + ' Mbps', '#2e7d32')
			]) ],
			[ _('PCDN 上传与日常延迟'), E('span', {}, [
				badge('PCDN-1: ' + (d.pcdn1_mbps || '0.0') + ' Mbps', '#6a1b9a'),
				badge('PCDN-2: ' + (d.pcdn2_mbps || '0.0') + ' Mbps', '#6a1b9a'),
				badge('日常排队延迟: ' + formatDelay(d.cake_delay), '#00695c')
			]) ],
			[ _('本次开机累计流量'), E('span', {}, [
				badge('总上传 ' + (d.wan_ul_gb || '0') + ' GB', '#37474f'),
				badge('总下载 ' + (d.wan_dl_gb || '0') + ' GB', '#455a64'),
				badge('网口1: ' + (d.pcdn1_gb || '0') + ' GB', '#546e7a'),
				badge('网口2: ' + (d.pcdn2_gb || '0') + ' GB', '#546e7a')
			]) ],
			[ _('硬件温度与处理器状态'), E('span', {}, [
				'处理器 ', formatTemp(d.cpu_temp),
				'固态硬盘 ', formatTemp(d.nvme_temp),
				'主板/芯片组 ', formatTemp(d.board_temp), formatTemp(d.pch_temp),
				badge((d.cpu_freq_mhz || '未知') + ' MHz · ' + formatGov(d.cpu_governor), '#455a64')
			]) ],
			[ _('6 网口实时协商速率'), E('span', {}, nicNodes) ],
			[ _('核心服务与实时连接数'), E('span', {}, [
				svcBadge('去广告DNS', d.svc_agh),
				svcBadge('SmartDNS', d.svc_sdns),
				svcBadge('CAKE整形', d.sqm_up),
				svcBadge('Lucky穿透', d.svc_lucky),
				svcBadge('UPnP映射', d.svc_upnp),
				svcBadge('多核均衡', d.svc_irq),
				badge('连接数 ' + (d.ct_cur || '0') + ' / ' + (d.ct_max || '0'), '#37474f')
			]) ]
		];

		var table = E('table', { 'class': 'table' });
		for (var i = 0; i < rows.length; i++) {
			table.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '26%' }, rows[i][0]),
				E('td', { 'class': 'td left' }, rows[i][1])
			]));
		}
		return table;
	}
});
