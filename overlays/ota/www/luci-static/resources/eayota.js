'use strict';
'require baseclass';
'require rpc';
'require ui';

var callOtaInfo = rpc.declare({
	object: 'eay-ota',
	method: 'info'
});

var callOtaCheck = rpc.declare({
	object: 'eay-ota',
	method: 'check'
});

var callOtaStatus = rpc.declare({
	object: 'eay-ota',
	method: 'status'
});

var callOtaSetConfig = rpc.declare({
	object: 'eay-ota',
	method: 'set_config',
	params: [ 'mirror_url', 'kernel_only_prompt' ]
});

var callOtaUpgrade = rpc.declare({
	object: 'eay-ota',
	method: 'upgrade',
	params: [ 'keep', 'force' ]
});

function formatTs(ts) {
	if (!ts || String(ts).length < 12)
		return ts || '-';
	var s = String(ts);
	return s.slice(0, 4) + '-' + s.slice(4, 6) + '-' + s.slice(6, 8) + ' ' + s.slice(8, 10) + ':' + s.slice(10, 12);
}

function makeBadge(text, bg, color, border) {
	return E('span', {
		'style': 'display:inline-block;padding:1px 7px;border-radius:999px;font-size:11px;font-weight:600;margin-left:6px;vertical-align:middle;background:' + bg + ';color:' + color + ';border:1px solid ' + border + ';'
	}, text);
}

return baseclass.extend({
	renderPanel: function() {
		var wrapper = E('div', {
			'id': 'eay-ota-inline',
			'style': 'margin-top:14px;padding-top:14px;border-top:1px solid rgba(128,128,128,0.18);'
		});

		var statusText = E('span', { 'style': 'font-size:13px;' }, _('正在检查在线更新...'));
		var badgeSlot = E('span');
		var detailBox = E('div', { 'style': 'margin-top:8px;' });
		var progressBox = E('div', { 'style': 'display:none;margin-top:10px;max-width:520px;' });

		var keepConfigCheckbox = E('input', { 'type': 'checkbox', 'checked': 'checked', 'style': 'margin-right:5px;vertical-align:middle;' });
		var kernelOnlyCheckbox = E('input', { 'type': 'checkbox', 'checked': 'checked', 'style': 'margin-right:5px;vertical-align:middle;' });

		var btnCheck = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-action' }, _('检查在线更新'));
		var btnUpgrade = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-apply', 'style': 'display:none;' }, _('验签并一键升级'));

		var mirrorInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': '可选：国内加速前缀，如 https://ghfast.top/（留空直连 GitHub）',
			'style': 'min-width:240px;max-width:380px;'
		});
		var btnSaveMirror = E('button', { 'type': 'button', 'class': 'btn cbi-button' }, _('保存'));

		var actionBar = E('div', {
			'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px;'
		}, [
			btnCheck,
			btnUpgrade,
			E('label', { 'style': 'display:inline-flex;align-items:center;font-size:13px;cursor:pointer;margin-left:4px;' }, [
				keepConfigCheckbox, _('保留当前配置')
			])
		]);

		var advSettings = E('details', { 'style': 'margin-top:10px;font-size:12px;opacity:0.85;' }, [
			E('summary', { 'style': 'cursor:pointer;' }, _('在线更新设置（国内加速镜像 / 提示策略）')),
			E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px;' }, [
				mirrorInput,
				btnSaveMirror
			]),
			E('label', { 'style': 'display:inline-flex;align-items:center;margin-top:6px;cursor:pointer;' }, [
				kernelOnlyCheckbox, _('仅在 Linux 内核版本升级时高亮提醒（同内核新构建保持低调提示）')
			])
		]);

		var row = E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title' }, _('在线固件更新 (OTA)')),
			E('div', { 'class': 'cbi-value-field' }, [
				E('div', { 'style': 'line-height:1.6;' }, [ statusText, badgeSlot ]),
				detailBox,
				progressBox,
				actionBar,
				advSettings
			])
		]);

		wrapper.appendChild(row);

		var state = { info: null, check: null, polling: false };

		function renderSigBadge(res) {
			badgeSlot.innerHTML = '';
			if (!res)
				return;
			if (res.sig_status === 'verified') {
				badgeSlot.appendChild(makeBadge('Ed25519 验签通过', 'rgba(22,163,74,0.12)', '#15803d', 'rgba(22,163,74,0.32)'));
			} else if (res.sig_status === 'unconfigured') {
				badgeSlot.appendChild(makeBadge('仅校验 SHA-256', 'rgba(217,119,6,0.12)', '#b45309', 'rgba(217,119,6,0.32)'));
			} else {
				badgeSlot.appendChild(makeBadge('签名校验失败', 'rgba(220,38,38,0.12)', '#b91c1c', 'rgba(220,38,38,0.32)'));
			}
		}

		function renderCheckResult(res) {
			detailBox.innerHTML = '';
			btnUpgrade.style.display = 'none';
			renderSigBadge(res);

			if (!res || !res.ok) {
				statusText.textContent = (res && res.error) ? res.error : _('检查更新失败，请确认网络连通性或配置国内加速前缀');
				statusText.style.color = '#b91c1c';
				return;
			}

			var kernelOnly = kernelOnlyCheckbox.checked;
			statusText.style.color = '';

			if (res.kernel_upgrade) {
				statusText.textContent = '发现新内核：Linux ' + res.local_kernel + ' → ' + res.remote_kernel;
				statusText.style.color = '#15803d';
				statusText.style.fontWeight = '600';
			} else if (res.build_upgrade) {
				statusText.style.fontWeight = kernelOnly ? '400' : '600';
				statusText.textContent = kernelOnly
					? '当前内核 Linux ' + res.local_kernel + ' 已是最新（远端有同内核新构建 ' + formatTs(res.remote_build_ts) + '）'
					: '发现新构建：Linux ' + res.remote_kernel + '（' + formatTs(res.remote_build_ts) + '）';
			} else {
				statusText.style.fontWeight = '400';
				statusText.textContent = '已是最新版本（Linux ' + res.local_kernel + ' · ' + formatTs(res.local_build_ts) + '）';
			}

			if (Array.isArray(res.changelog) && res.changelog.length > 0) {
				var openByDefault = res.kernel_upgrade || (res.build_upgrade && !kernelOnly);
				var clSummary = E('summary', { 'style': 'cursor:pointer;font-size:12px;opacity:0.8;' },
					openByDefault ? _('本次更新日志') : _('查看当前版本更新日志'));
				var list = E('ul', { 'style': 'margin:6px 0 4px 18px;padding:0;font-size:12px;line-height:1.65;' });
				res.changelog.forEach(function(item) {
					list.appendChild(E('li', {}, String(item)));
				});
				var clWrap = E('details', openByDefault ? { 'open': 'open', 'style': 'margin-top:4px;' } : { 'style': 'margin-top:4px;' }, [
					clSummary,
					list
				]);
				if (res.notes_url) {
					clWrap.appendChild(E('div', { 'style': 'font-size:12px;margin:2px 0 0 18px;' }, [
						E('a', { 'href': res.notes_url, 'target': '_blank', 'rel': 'noopener noreferrer' }, _('查看 GitHub Release 详情 ↗'))
					]));
				}
				detailBox.appendChild(clWrap);
			}

			if ((res.kernel_upgrade || res.build_upgrade) && res.sig_ok) {
				btnUpgrade.style.display = '';
				btnUpgrade.textContent = res.kernel_upgrade
					? _('在线升级到 Linux ' + res.remote_kernel)
					: _('更新到新构建版');
			}
		}

		function doCheck() {
			btnCheck.disabled = true;
			btnCheck.textContent = _('检查中...');
			return callOtaCheck().then(function(res) {
				state.check = res;
				renderCheckResult(res);
			}).catch(function(err) {
				renderCheckResult({ ok: false, error: String(err) });
			}).finally(function() {
				btnCheck.disabled = false;
				btnCheck.textContent = _('检查在线更新');
			});
		}

		function pollProgress() {
			if (state.polling)
				return;
			state.polling = true;
			progressBox.style.display = '';

			function tick() {
				callOtaStatus().then(function(st) {
					var pct = (st && typeof st.percent === 'number') ? st.percent : 0;
					var msg = (st && st.message) ? st.message : _('正在执行...');
					progressBox.innerHTML = '';
					progressBox.appendChild(E('div', { 'style': 'font-size:12px;font-weight:600;margin-bottom:4px;' }, msg + ' (' + pct + '%)'));
					progressBox.appendChild(E('div', { 'style': 'height:5px;border-radius:3px;background:rgba(128,128,128,0.2);overflow:hidden;' }, [
						E('div', { 'style': 'height:100%;width:' + pct + '%;background:#2563eb;transition:width 0.3s ease;' })
					]));

					if (st && st.phase === 'error') {
						state.polling = false;
						btnUpgrade.disabled = false;
						btnCheck.disabled = false;
						return;
					}
					if (st && st.phase === 'flashing') {
						state.polling = false;
						return;
					}
					window.setTimeout(tick, 1500);
				}).catch(function() {
					progressBox.innerHTML = '';
					progressBox.appendChild(E('div', { 'style': 'font-size:12px;font-weight:600;' }, _('正在刷写并重启路由器，请等待约 1~2 分钟后刷新页面...')));
					state.polling = false;
				});
			}
			tick();
		}

		btnCheck.addEventListener('click', function() {
			doCheck();
		});

		btnSaveMirror.addEventListener('click', function() {
			btnSaveMirror.disabled = true;
			callOtaSetConfig(mirrorInput.value.trim(), kernelOnlyCheckbox.checked).then(function() {
				ui.addNotification(null, E('p', _('OTA 设置已保存')), 'info');
				if (state.check)
					renderCheckResult(state.check);
			}).catch(function(err) {
				ui.addNotification(null, E('p', _('保存失败：') + String(err)), 'error');
			}).finally(function() {
				btnSaveMirror.disabled = false;
			});
		});

		btnUpgrade.addEventListener('click', function() {
			var res = state.check;
			if (!res || !res.ok)
				return;
			var keep = keepConfigCheckbox.checked;
			var msg = '确认在线升级到 Linux ' + res.remote_kernel + '（构建 ' + formatTs(res.remote_build_ts) + '）？\n' +
				(keep ? '将保留当前所有配置，升级完成后路由器会自动重启。' : '注意：已取消保留配置，升级后将恢复出厂默认配置！');
			if (!window.confirm(msg))
				return;

			btnUpgrade.disabled = true;
			btnCheck.disabled = true;
			callOtaUpgrade(keep, false).then(function() {
				pollProgress();
			}).catch(function(err) {
				btnUpgrade.disabled = false;
				btnCheck.disabled = false;
				ui.addNotification(null, E('p', _('启动升级失败：') + String(err)), 'error');
			});
		});

		callOtaInfo().then(function(info) {
			state.info = info;
			if (info && info.ok) {
				mirrorInput.value = info.mirror_url || '';
				kernelOnlyCheckbox.checked = (info.kernel_only_prompt !== false);
				doCheck();
			} else {
				statusText.textContent = _('未能读取 OTA 本地元数据');
			}
		}).catch(function() {
			statusText.textContent = _('OTA 后端服务未就绪（rpcd eay-ota）');
		});

		return wrapper;
	}
});
