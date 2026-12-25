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
	params: [ 'mirror_url', 'kernel_only_prompt', 'cloud_url' ]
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
			'style': 'width:100%;'
		});

		var keepConfigCheckbox = E('input', { 'type': 'checkbox', 'checked': 'checked', 'style': 'margin-right:5px;vertical-align:middle;' });
		var kernelOnlyCheckbox = E('input', { 'type': 'checkbox', 'checked': 'checked', 'style': 'margin-right:5px;vertical-align:middle;' });

		var btnCheck = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-action' }, _('在线更新'));
		var btnUpgrade = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-apply', 'style': 'display:none;' }, _('一键升级'));

		// 按钮行固定在最上方，不受下方提示信息挤压抖动
		var actionBar = E('div', {
			'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;'
		}, [
			btnCheck,
			btnUpgrade,
			E('label', { 'style': 'display:inline-flex;align-items:center;font-size:13px;cursor:pointer;margin-left:4px;' }, [
				keepConfigCheckbox, _('保留当前配置')
			])
		]);

		var statusRow = E('div', { 'style': 'margin-top:8px;line-height:1.6;min-height:20px;' });
		var statusText = E('span', { 'style': 'font-size:12px;opacity:0.85;' }, _('正在检测版本...'));
		var badgeSlot = E('span');
		statusRow.appendChild(statusText);
		statusRow.appendChild(badgeSlot);

		var detailBox = E('div', { 'style': 'margin-top:6px;' });
		var progressBox = E('div', { 'style': 'display:none;margin-top:8px;max-width:520px;' });

		var cloudInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': '可选：私有 S3/RustFS 域名地址，如 http://s3.example.com/openwrt-ota（留空使用固件内置域名）',
			'style': 'min-width:240px;max-width:440px;flex:1;'
		});
		var cloudHint = E('div', { 'style': 'font-size:11px;opacity:0.7;margin-top:4px;display:none;' });
		var mirrorInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': '可选：国内加速前缀，如 https://ghproxy.net/（留空直连 GitHub）',
			'style': 'min-width:240px;max-width:380px;'
		});
		var btnSaveMirror = E('button', { 'type': 'button', 'class': 'btn cbi-button' }, _('保存'));

		var advSettings = E('details', { 'style': 'margin-top:8px;font-size:12px;opacity:0.85;' }, [
			E('summary', { 'style': 'cursor:pointer;' }, _('在线更新设置（私有云域名 / 加速镜像 / 提示策略）')),
			E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px;' }, [
				E('span', { 'style': 'min-width:72px;opacity:0.8;' }, _('私有云源：')),
				cloudInput
			]),
			cloudHint,
			E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px;' }, [
				E('span', { 'style': 'min-width:72px;opacity:0.8;' }, _('加速前缀：')),
				mirrorInput,
				btnSaveMirror
			]),
			E('label', { 'style': 'display:inline-flex;align-items:center;margin-top:6px;cursor:pointer;' }, [
				kernelOnlyCheckbox, _('仅在 Linux 内核版本升级时高亮提醒（同内核新构建保持低调提示）')
			])
		]);

		wrapper.appendChild(actionBar);
		wrapper.appendChild(statusRow);
		wrapper.appendChild(detailBox);
		wrapper.appendChild(progressBox);
		wrapper.appendChild(advSettings);

		var state = { info: null, check: null, polling: false };

		function renderSigBadge(res) {
			badgeSlot.innerHTML = '';
			// 仅在成功拉取到远端清单时才展示签名状态，避免网络超时误报“签名校验失败”
			if (!res || !res.ok)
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
				var rawErr = (res && res.error) ? String(res.error) : '';
				if (/timed out|timeout/i.test(rawErr)) {
					statusText.textContent = _('连接 GitHub 超时，请在下方「在线更新设置」配置国内加速镜像后重试');
				} else {
					statusText.textContent = rawErr || _('无法获取远端更新清单，请检查网络或在下方配置国内加速前缀');
				}
				statusText.style.color = '#b91c1c';
				statusText.style.fontWeight = '400';
				return;
			}

			var kernelOnly = kernelOnlyCheckbox.checked;
			var sizeText = (res.file_size && res.file_size > 0)
				? (' · ' + (res.file_size / 1048576).toFixed(1) + ' MB')
				: '';
			statusText.style.color = '';

			if (res.kernel_upgrade) {
				statusText.textContent = '发现新内核：Linux ' + res.local_kernel + ' → ' + res.remote_kernel + sizeText;
				statusText.style.color = '#15803d';
				statusText.style.fontWeight = '600';
			} else if (res.build_upgrade) {
				statusText.style.fontWeight = kernelOnly ? '400' : '600';
				statusText.textContent = kernelOnly
					? '当前内核 Linux ' + res.local_kernel + ' 已是最新（远端有同内核新构建 ' + formatTs(res.remote_build_ts) + sizeText + '）'
					: '发现新构建：Linux ' + res.remote_kernel + '（' + formatTs(res.remote_build_ts) + sizeText + '）';
			} else {
				statusText.style.fontWeight = '400';
				statusText.textContent = '已是最新版本（Linux ' + res.local_kernel + ' · ' + formatTs(res.local_build_ts) + sizeText + '）';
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
					? _('升级到 Linux ' + res.remote_kernel)
					: _('更新到新构建版');
			}
		}

		function doCheck() {
			btnCheck.disabled = true;
			btnCheck.textContent = _('检测中...');
			return callOtaCheck().then(function(res) {
				state.check = res;
				renderCheckResult(res);
			}).catch(function(err) {
				renderCheckResult({ ok: false, error: String(err) });
			}).finally(function() {
				btnCheck.disabled = false;
				btnCheck.textContent = _('在线更新');
			});
		}

		function showUpgradeModal(initialMsg) {
			var oldMask = document.getElementById('eay-ota-fullscreen-mask');
			if (oldMask && oldMask.parentNode)
				oldMask.parentNode.removeChild(oldMask);

			if (!document.getElementById('eay-ota-spin-style')) {
				var st = document.createElement('style');
				st.id = 'eay-ota-spin-style';
				st.textContent = '@keyframes eayOtaSpin{from{transform:rotate(0deg)}to{transform:rotate(360deg)}}';
				document.head.appendChild(st);
			}

			var spinner = E('div', {
				'id': 'eay-ota-fs-spinner',
				'style': 'width:44px;height:44px;margin:0 auto 16px;border:4px solid rgba(255,255,255,0.22);border-top-color:#3b82f6;border-radius:50%;animation:eayOtaSpin 0.85s linear infinite;'
			});
			var titleEl = E('div', { 'style': 'font-size:18px;font-weight:600;color:#ffffff;margin-bottom:10px;' }, _('正在执行 EAY 在线安全升级'));
			var msgEl = E('div', { 'style': 'font-size:14px;color:#e2e8f0;margin-bottom:14px;line-height:1.6;' }, initialMsg || _('正在启动后台升级任务...'));
			var barFill = E('div', { 'style': 'height:100%;width:5%;background:#3b82f6;transition:width 0.35s ease;border-radius:4px;' });
			var barWrap = E('div', { 'style': 'height:8px;border-radius:4px;background:rgba(255,255,255,0.16);overflow:hidden;margin-bottom:14px;' }, [ barFill ]);
			var tipEl = E('div', { 'style': 'font-size:12px;color:#94a3b8;line-height:1.6;' }, _('升级过程中已锁定页面防误触，请勿关闭路由器电源或刷新页面...'));
			var closeBtn = E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-action',
				'style': 'display:none;margin-top:16px;',
				'click': function() {
					if (overlay && overlay.parentNode)
						overlay.parentNode.removeChild(overlay);
				}
			}, _('关闭'));

			var card = E('div', {
				'style': 'width:90%;max-width:460px;padding:28px 26px;border-radius:14px;background:rgba(15,23,42,0.92);border:1px solid rgba(255,255,255,0.14);box-shadow:0 20px 50px rgba(0,0,0,0.45);text-align:center;'
			}, [
				spinner,
				titleEl,
				msgEl,
				barWrap,
				tipEl,
				closeBtn
			]);

			var overlay = E('div', {
				'id': 'eay-ota-fullscreen-mask',
				'style': 'position:fixed;inset:0;z-index:999999;background:rgba(15,23,42,0.72);backdrop-filter:blur(6px);-webkit-backdrop-filter:blur(6px);display:flex;align-items:center;justify-content:center;'
			}, [ card ]);

			document.body.appendChild(overlay);
			return { overlay: overlay, spinner: spinner, msgEl: msgEl, barFill: barFill, tipEl: tipEl, closeBtn: closeBtn };
		}

		function waitReconnect(modal) {
			modal.msgEl.textContent = _('全部安全校验通过！正在刷写固件并重启路由器...');
			modal.barFill.style.width = '100%';
			modal.barFill.style.background = '#22c55e';
			modal.spinner.style.borderTopColor = '#22c55e';
			modal.tipEl.textContent = _('刷写并重启约需 1~2 分钟，路由器恢复在线后本页面将自动刷新，请勿断电。');
			var attempts = 0;
			function ping() {
				attempts++;
				window.setTimeout(function() {
					fetch(window.location.pathname, { cache: 'no-store' }).then(function(r) {
						if (r && r.ok) {
							window.location.reload();
						} else if (attempts < 60) {
							ping();
						}
					}).catch(function() {
						if (attempts < 60)
							ping();
					});
				}, 3000);
			}
			window.setTimeout(ping, 15000);
		}

		function pollProgress(modal) {
			if (state.polling)
				return;
			state.polling = true;
			progressBox.style.display = 'none';

			function tick() {
				callOtaStatus().then(function(st) {
					var pct = (st && typeof st.percent === 'number') ? st.percent : 0;
					var msg = (st && st.message) ? st.message : _('正在执行...');
					modal.msgEl.textContent = msg + ' (' + pct + '%)';
					modal.barFill.style.width = pct + '%';

					if (st && st.phase === 'error') {
						state.polling = false;
						modal.spinner.style.animation = 'none';
						modal.spinner.style.borderTopColor = '#ef4444';
						modal.barFill.style.background = '#ef4444';
						modal.tipEl.textContent = _('升级已安全中止，当前系统未受任何影响。');
						modal.closeBtn.style.display = '';
						btnUpgrade.disabled = false;
						btnCheck.disabled = false;
						return;
					}
					if (st && st.phase === 'flashing') {
						state.polling = false;
						waitReconnect(modal);
						return;
					}
					window.setTimeout(tick, 1000);
				}).catch(function() {
					state.polling = false;
					waitReconnect(modal);
				});
			}
			tick();
		}

		btnCheck.addEventListener('click', function() {
			doCheck();
		});

		btnSaveMirror.addEventListener('click', function() {
			btnSaveMirror.disabled = true;
			callOtaSetConfig(mirrorInput.value.trim(), kernelOnlyCheckbox.checked, cloudInput.value.trim()).then(function() {
				ui.addNotification(null, E('p', _('OTA 设置已保存')), 'info');
				doCheck();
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
			var modal = showUpgradeModal(_('正在启动后台升级任务... (5%)'));
			callOtaUpgrade(keep, false).then(function() {
				pollProgress(modal);
			}).catch(function(err) {
				if (modal.overlay && modal.overlay.parentNode)
					modal.overlay.parentNode.removeChild(modal.overlay);
				btnUpgrade.disabled = false;
				btnCheck.disabled = false;
				ui.addNotification(null, E('p', _('启动升级失败：') + String(err)), 'error');
			});
		});

		callOtaInfo().then(function(info) {
			state.info = info;
			if (info && info.ok) {
				cloudInput.value = info.cloud_url || '';
				if (info.default_cloud_url) {
					cloudHint.style.display = '';
					cloudHint.textContent = '当前固件内置私有云源：' + info.default_cloud_url;
				}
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
