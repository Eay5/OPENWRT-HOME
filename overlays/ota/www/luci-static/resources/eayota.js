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
		'style': 'display:inline-block;padding:2px 8px;border-radius:999px;font-size:12px;font-weight:600;margin-left:6px;background:' + bg + ';color:' + color + ';border:1px solid ' + border + ';'
	}, text);
}

return baseclass.extend({
	renderPanel: function() {
		var container = E('div', {
			'class': 'cbi-section',
			'id': 'eay-ota-section',
			'style': 'margin-bottom:16px;padding:16px;border-radius:10px;border:1px solid rgba(128,128,128,0.22);background:rgba(128,128,128,0.04);'
		});

		var headerRow = E('div', {
			'style': 'display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-bottom:10px;'
		}, [
			E('h3', { 'style': 'margin:0;font-size:16px;' }, _('EAY 在线固件更新 (OTA)')),
			E('div', { 'id': 'eay-ota-badges' })
		]);

		var infoBox = E('div', { 'id': 'eay-ota-info', 'style': 'font-size:13px;opacity:0.88;margin-bottom:10px;' }, _('正在读取本地固件信息...'));
		var resultBox = E('div', { 'id': 'eay-ota-result', 'style': 'margin-bottom:12px;' });
		var progressBox = E('div', { 'id': 'eay-ota-progress', 'style': 'display:none;margin-bottom:12px;padding:10px 12px;border-radius:8px;border:1px solid rgba(37,99,235,0.3);background:rgba(37,99,235,0.06);' });

		var mirrorInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': '可选：国内加速前缀，如 https://ghfast.top/（留空直连 GitHub）',
			'style': 'min-width:260px;flex:1;max-width:440px;'
		});

		var kernelOnlyCheckbox = E('input', { 'type': 'checkbox', 'checked': 'checked', 'style': 'margin-right:6px;' });
		var keepConfigCheckbox = E('input', { 'type': 'checkbox', 'checked': 'checked', 'style': 'margin-right:6px;' });

		var btnCheck = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-action' }, _('检查更新'));
		var btnSaveMirror = E('button', { 'type': 'button', 'class': 'btn cbi-button' }, _('保存设置'));
		var btnUpgrade = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-apply', 'style': 'display:none;' }, _('验签并一键升级'));

		var controlsRow = E('div', {
			'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:10px;margin-top:8px;'
		}, [
			btnCheck,
			btnUpgrade,
			E('label', { 'style': 'display:inline-flex;align-items:center;font-size:13px;cursor:pointer;' }, [
				keepConfigCheckbox, _('升级时保留当前配置')
			])
		]);

		var settingsRow = E('details', { 'style': 'margin-top:12px;font-size:13px;' }, [
			E('summary', { 'style': 'cursor:pointer;opacity:0.8;' }, _('高级设置（国内 GitHub 加速前缀 / 提示策略）')),
			E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px;' }, [
				mirrorInput,
				btnSaveMirror
			]),
			E('label', { 'style': 'display:inline-flex;align-items:center;margin-top:8px;cursor:pointer;' }, [
				kernelOnlyCheckbox, _('仅在 Linux 内核版本升级时高亮提醒（同内核新构建保持低调提示）')
			])
		]);

		container.appendChild(headerRow);
		container.appendChild(infoBox);
		container.appendChild(resultBox);
		container.appendChild(progressBox);
		container.appendChild(controlsRow);
		container.appendChild(settingsRow);

		var state = { info: null, check: null, polling: false };

		function renderSigBadge(res) {
			var badges = headerRow.querySelector('#eay-ota-badges');
			badges.innerHTML = '';
			if (!res)
				return;
			if (res.sig_status === 'verified') {
				badges.appendChild(makeBadge('Ed25519 验签通过', 'rgba(22,163,74,0.12)', '#15803d', 'rgba(22,163,74,0.35)'));
			} else if (res.sig_status === 'unconfigured') {
				badges.appendChild(makeBadge('未配置签名公钥 (仅校验 SHA-256)', 'rgba(217,119,6,0.12)', '#b45309', 'rgba(217,119,6,0.35)'));
			} else {
				badges.appendChild(makeBadge('签名校验失败', 'rgba(220,38,38,0.12)', '#b91c1c', 'rgba(220,38,38,0.35)'));
			}
		}

		function renderCheckResult(res) {
			resultBox.innerHTML = '';
			btnUpgrade.style.display = 'none';
			renderSigBadge(res);

			if (!res || !res.ok) {
				resultBox.appendChild(E('div', {
					'style': 'padding:10px 12px;border-radius:8px;border:1px solid rgba(220,38,38,0.3);background:rgba(220,38,38,0.06);font-size:13px;'
				}, (res && res.error) ? res.error : _('检查更新失败，请确认网络连通性或配置国内加速前缀。')));
				return;
			}

			var kernelOnly = kernelOnlyCheckbox.checked;
			var bannerStyle, bannerTitle;

			if (res.kernel_upgrade) {
				bannerStyle = 'padding:12px 14px;border-radius:8px;border:1px solid rgba(22,163,74,0.4);background:rgba(22,163,74,0.08);';
				bannerTitle = '发现 Linux 新内核版本：' + res.local_kernel + ' → ' + res.remote_kernel + (res.custom_tag ? '（' + res.custom_tag + '）' : '');
			} else if (res.build_upgrade) {
				if (kernelOnly) {
					bannerStyle = 'padding:10px 12px;border-radius:8px;border:1px solid rgba(128,128,128,0.28);background:rgba(128,128,128,0.06);';
					bannerTitle = '当前 Linux 内核 (' + res.local_kernel + ') 已是最新；远端有同内核新构建版 (' + formatTs(res.remote_build_ts) + ')，可按需更新';
				} else {
					bannerStyle = 'padding:12px 14px;border-radius:8px;border:1px solid rgba(37,99,235,0.35);background:rgba(37,99,235,0.07);';
					bannerTitle = '发现新固件构建：Linux ' + res.remote_kernel + '（构建 ' + formatTs(res.remote_build_ts) + '）';
				}
			} else {
				bannerStyle = 'padding:10px 12px;border-radius:8px;border:1px solid rgba(128,128,128,0.22);background:rgba(128,128,128,0.04);';
				bannerTitle = '当前已是最新版本（Linux ' + res.local_kernel + ' · 构建 ' + formatTs(res.local_build_ts) + '）';
			}

			var box = E('div', { 'style': bannerStyle }, [
				E('div', { 'style': 'font-weight:600;font-size:14px;margin-bottom:6px;' }, bannerTitle)
			]);

			if (Array.isArray(res.changelog) && res.changelog.length > 0) {
				var list = E('ul', { 'style': 'margin:6px 0 6px 18px;padding:0;font-size:13px;line-height:1.6;' });
				res.changelog.forEach(function(item) {
					list.appendChild(E('li', {}, String(item)));
				});
				box.appendChild(E('div', { 'style': 'font-size:12px;opacity:0.75;margin-top:4px;' }, _('更新日志：')));
				box.appendChild(list);
			}

			if (res.notes_url) {
				box.appendChild(E('div', { 'style': 'font-size:12px;margin-top:6px;' }, [
					E('a', { 'href': res.notes_url, 'target': '_blank', 'rel': 'noopener noreferrer' }, _('查看 GitHub Release 详情 ↗'))
				]));
			}

			resultBox.appendChild(box);

			if ((res.kernel_upgrade || res.build_upgrade) && res.sig_ok) {
				btnUpgrade.style.display = '';
				btnUpgrade.textContent = res.kernel_upgrade
					? _('升级到新内核 ' + res.remote_kernel)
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
				btnCheck.textContent = _('重新检查');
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
					progressBox.appendChild(E('div', { 'style': 'font-size:13px;font-weight:600;margin-bottom:6px;' }, msg + ' (' + pct + '%)'));
					progressBox.appendChild(E('div', { 'style': 'height:6px;border-radius:3px;background:rgba(128,128,128,0.2);overflow:hidden;' }, [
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
					progressBox.appendChild(E('div', { 'style': 'font-size:13px;font-weight:600;' }, _('路由器可能正在刷写并重启，请等待约 1~2 分钟后刷新页面...')));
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
				infoBox.textContent = '当前固件：' + info.firmware_name +
					' ｜ 标识：' + info.target +
					' ｜ 当前内核：Linux ' + info.local_kernel +
					' ｜ 构建时间：' + formatTs(info.local_build_ts);
				doCheck();
			} else {
				infoBox.textContent = _('未能读取 OTA 本地元数据');
			}
		}).catch(function() {
			infoBox.textContent = _('OTA 后端服务未就绪（rpcd eay-ota）');
		});

		return container;
	}
});

