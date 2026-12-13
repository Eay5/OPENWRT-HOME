'use strict';
'require baseclass';
'require rpc';

var callPhysicalSensors = rpc.declare({
	object: 'physical-sensors',
	method: 'info'
});

function formatTemp(val) {
	if (!val || val === 'N/A')
		return E('span', { 'style': 'color:#888' }, 'N/A');
	var num = parseFloat(val);
	var color = '#2e7d32';
	if (num >= 75)
		color = '#d32f2f';
	else if (num >= 55)
		color = '#ed6c02';
	return E('span', { 'style': 'font-weight:600;color:' + color }, val + ' °C');
}

return baseclass.extend({
	title: _('硬件温度与物理网口'),

	load: function() {
		return callPhysicalSensors().catch(function() { return {}; });
	},

	render: function(data) {
		if (!data || !data.cpu_temp)
			return null;

		var rows = [
			[ _('CPU 温度 / 频率'), E('span', {}, [
				formatTemp(data.cpu_temp),
				'  (', data.cpu_freq_mhz || 'N/A', ' MHz · ', data.cpu_governor || 'N/A', ')'
			]) ],
			[ _('NVMe 硬盘温度'), formatTemp(data.nvme_temp) ],
			[ _('主板 / 芯片组温度'), E('span', {}, [
				formatTemp(data.board_temp),
				' / ',
				formatTemp(data.pch_temp)
			]) ],
			[ _('物理网口实时速率'), E('code', { 'style': 'font-size:12px' }, data.nics || 'N/A') ]
		];

		var table = E('table', { 'class': 'table' });
		for (var i = 0; i < rows.length; i++) {
			table.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '33%' }, rows[i][0]),
				E('td', { 'class': 'td left' }, rows[i][1])
			]));
		}
		return table;
	}
});
