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
	params: [ 'mirror_url', 'kernel_only_prompt', 'cloud_url', 'auto_update', 'auto_update_policy', 'auto_update_hour', 'auto_update_weekday' ]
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

function formatCurrentVers(res) {
	var parts = [];
	if (res.local_kernel)
		parts.push('Linux ' + res.local_kernel);
	if (res.local_openwrt_ver)
		parts.push('OpenWrt ' + res.local_openwrt_ver);
	return parts.join(' · ') || '-';
}

function filterChangelog(items) {
	if (!Array.isArray(items))
		return [];
	return items.map(function(x) {
		return String(x || '').trim();
	}).filter(function(s) {
		return s && s.indexOf('基线') === -1 && s.indexOf('【内核版本】当前搭载') === -1;
	});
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
		var autoUpdateCheckbox = E('input', { 'type': 'checkbox', 'style': 'margin-right:5px;vertical-align:middle;' });
		var autoWeekdaySelect = E('select', { 'class': 'cbi-input-select', 'style': 'width:auto;min-width:86px;' }, [
			E('option', { 'value': '*' }, _('每天')),
			E('option', { 'value': '0' }, _('每周日')),
			E('option', { 'value': '1' }, _('每周一')),
			E('option', { 'value': '2' }, _('每周二')),
			E('option', { 'value': '3' }, _('每周三')),
			E('option', { 'value': '4' }, _('每周四')),
			E('option', { 'value': '5' }, _('每周五')),
			E('option', { 'value': '6' }, _('每周六'))
		]);
		var autoHourOptions = [];
		for (var hi = 0; hi < 24; hi++) {
			var hLabel = (hi < 10 ? '0' : '') + hi + ':15';
			autoHourOptions.push(E('option', { 'value': String(hi) }, hLabel));
		}
		var autoHourSelect = E('select', { 'class': 'cbi-input-select', 'style': 'width:auto;min-width:78px;' }, autoHourOptions);
		autoHourSelect.value = '4';
		var autoPolicySelect = E('select', { 'class': 'cbi-input-select', 'style': 'width:auto;min-width:190px;' }, [
			E('option', { 'value': 'system' }, _('仅内核或 OpenWrt 升级时')),
			E('option', { 'value': 'all' }, _('任意新构建均自动更新'))
		]);
		var autoStatusHint = E('div', { 'style': 'font-size:11px;opacity:0.72;margin-top:4px;display:none;' });

		var btnSaveMirror = E('button', { 'type': 'button', 'class': 'btn cbi-button' }, _('保存'));

		var advSettings = E('details', { 'style': 'margin-top:8px;font-size:12px;opacity:0.85;' }, [
			E('summary', { 'style': 'cursor:pointer;' }, _('在线更新设置（私有云域名 / 加速镜像 / 定时自动更新）')),
			E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px;' }, [
				E('span', { 'style': 'min-width:72px;opacity:0.8;' }, _('私有云源：')),
				cloudInput
			]),
			cloudHint,
			E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px;' }, [
				E('span', { 'style': 'min-width:72px;opacity:0.8;' }, _('加速前缀：')),
				mirrorInput
			]),
			E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px;' }, [
				E('label', { 'style': 'display:inline-flex;align-items:center;cursor:pointer;' }, [
					autoUpdateCheckbox, _('开启定时自动更新')
				]),
				autoWeekdaySelect,
				autoHourSelect,
				autoPolicySelect
			]),
			autoStatusHint,
			E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:12px;margin-top:8px;' }, [
				E('label', { 'style': 'display:inline-flex;align-items:center;cursor:pointer;' }, [
					kernelOnlyCheckbox, _('仅在 Linux 内核或 OpenWrt 版本升级时高亮提醒（其余构建保持低调提示）')
				]),
				btnSaveMirror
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
			// 正常通过签名校验或未配置公钥时保持界面干净；仅在明确验签失败时显示红色告警
			if (res && res.ok && !res.sig_ok) {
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
					statusText.textContent = _('连接超时，请在下方「在线更新设置」检查私有云域名或加速镜像');
				} else {
					statusText.textContent = rawErr || _('无法获取远端更新清单，请检查网络或在下方配置加速镜像');
				}
				statusText.style.color = '#b91c1c';
				statusText.style.fontWeight = '400';
				return;
			}

			var kernelOnly = kernelOnlyCheckbox.checked;
			var sizeText = (res.file_size && res.file_size > 0)
				? (' · ' + (res.file_size / 1048576).toFixed(1) + ' MB')
				: '';
			var filteredLog = filterChangelog(res.changelog);
			statusText.style.color = '';

			if (!res.kernel_upgrade && !res.openwrt_upgrade && !res.build_upgrade) {
				statusText.style.fontWeight = '400';
				statusText.textContent = '当前已是最新版本，暂无升级（' + formatCurrentVers(res) + '）';
				return;
			}

			var highlights = [];
			if (res.kernel_upgrade)
				highlights.push('Linux 内核 ' + res.local_kernel + ' → ' + res.remote_kernel);
			if (res.openwrt_upgrade)
				highlights.push('OpenWrt ' + res.local_openwrt_ver + ' → ' + res.remote_openwrt_ver);

			if (highlights.length > 0) {
				statusText.textContent = '发现系统更新：' + highlights.join(' ｜ ') + sizeText;
				statusText.style.color = '#15803d';
				statusText.style.fontWeight = '600';
			} else if (filteredLog.length > 0) {
				statusText.style.fontWeight = kernelOnly ? '400' : '600';
				statusText.textContent = '发现更新（内核与 OpenWrt 版本无变化）' + sizeText;
			} else {
				statusText.style.fontWeight = kernelOnly ? '400' : '600';
				statusText.textContent = '发现新构建（' + formatTs(res.remote_build_ts) + sizeText + '），内核与 OpenWrt 版本无变化';
			}

			if (filteredLog.length > 0) {
				var openByDefault = (highlights.length > 0) || !kernelOnly;
				var clSummary = E('summary', { 'style': 'cursor:pointer;font-size:12px;opacity:0.85;' }, _('本次更新内容'));
				var list = E('ul', { 'style': 'margin:6px 0 4px 18px;padding:0;font-size:12px;line-height:1.65;' });
				filteredLog.forEach(function(item) {
					list.appendChild(E('li', {}, item));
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

			if (res.sig_ok) {
				btnUpgrade.style.display = '';
				btnUpgrade.textContent = (highlights.length > 0) ? _('立即更新') : _('更新到此构建');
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
			var titleEl = E('div', { 'style': 'font-size:18px;font-weight:600;color:#ffffff;margin-bottom:10px;' }, _('正在执行在线更新'));
			var msgEl = E('div', { 'style': 'font-size:14px;color:#e2e8f0;margin-bottom:12px;line-height:1.6;' }, initialMsg || _('正在启动后台升级任务...'));
			var barFill = E('div', { 'style': 'height:100%;width:5%;background:#3b82f6;transition:width 0.35s ease;border-radius:4px;' });
			var barWrap = E('div', { 'style': 'height:8px;border-radius:4px;background:rgba(255,255,255,0.16);overflow:hidden;margin-bottom:10px;' }, [ barFill ]);
			var timerEl = E('div', { 'style': 'font-size:12px;color:#cbd5e1;margin-bottom:6px;' }, _('已耗时 0 秒'));
			var tipEl = E('div', { 'style': 'font-size:12px;color:#94a3b8;line-height:1.6;' }, _('升级过程中已锁定页面防误触，请勿关闭路由器电源或刷新页面...'));
			var btnProbeNow = E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-apply',
				'style': 'display:none;'
			}, _('重新检测后台'));
			var btnReloadNow = E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-action',
				'style': 'display:none;',
				'click': function() {
					window.location.href = window.location.pathname;
				}
			}, _('手动刷新页面'));
			var closeBtn = E('button', {
				'type': 'button',
				'class': 'btn cbi-button',
				'style': 'display:none;'
			}, _('关闭'));
			var btnRow = E('div', {
				'style': 'display:flex;align-items:center;justify-content:center;flex-wrap:wrap;gap:8px;margin-top:16px;'
			}, [ btnProbeNow, btnReloadNow, closeBtn ]);

			var card = E('div', {
				'style': 'width:90%;max-width:460px;padding:28px 26px;border-radius:14px;background:rgba(15,23,42,0.92);border:1px solid rgba(255,255,255,0.14);box-shadow:0 20px 50px rgba(0,0,0,0.45);text-align:center;'
			}, [
				spinner,
				titleEl,
				msgEl,
				barWrap,
				timerEl,
				tipEl,
				btnRow
			]);

			var overlay = E('div', {
				'id': 'eay-ota-fullscreen-mask',
				'style': 'position:fixed;inset:0;z-index:999999;background:rgba(15,23,42,0.72);backdrop-filter:blur(6px);-webkit-backdrop-filter:blur(6px);display:flex;align-items:center;justify-content:center;'
			}, [ card ]);

			var modal = {
				overlay: overlay,
				spinner: spinner,
				msgEl: msgEl,
				barFill: barFill,
				timerEl: timerEl,
				tipEl: tipEl,
				btnProbeNow: btnProbeNow,
				btnReloadNow: btnReloadNow,
				closeBtn: closeBtn,
				timerId: null,
				probeId: null,
				closed: false,
				startTs: Date.now()
			};

			function stopTimers() {
				if (modal.timerId) {
					window.clearInterval(modal.timerId);
					modal.timerId = null;
				}
				if (modal.probeId) {
					window.clearTimeout(modal.probeId);
					modal.probeId = null;
				}
			}

			modal.stopTimers = stopTimers;
			modal.timerId = window.setInterval(function() {
				var sec = Math.max(0, Math.floor((Date.now() - modal.startTs) / 1000));
				modal.timerEl.textContent = modal.waitMode ? ('已等待 ' + sec + ' 秒') : ('已耗时 ' + sec + ' 秒');
			}, 1000);

			closeBtn.addEventListener('click', function() {
				modal.closed = true;
				stopTimers();
				state.polling = false;
				if (overlay && overlay.parentNode)
					overlay.parentNode.removeChild(overlay);
				btnUpgrade.disabled = false;
				btnCheck.disabled = false;
			});

			document.body.appendChild(overlay);
			return modal;
		}

		function fetchWithTimeout(url, timeoutMs) {
			if (typeof AbortController === 'undefined') {
				return fetch(url, { cache: 'no-store' });
			}
			var ctrl = new AbortController();
			var tid = window.setTimeout(function() { ctrl.abort(); }, timeoutMs);
			return fetch(url, { cache: 'no-store', signal: ctrl.signal }).finally(function() {
				window.clearTimeout(tid);
			});
		}

		function waitReconnect(modal, customMaxSec) {
			var maxWaitSec = customMaxSec || 180;
			modal.waitMode = true;
			modal.startTs = Date.now();
			modal.spinner.style.animation = 'eayOtaSpin 0.85s linear infinite';
			modal.spinner.style.borderTopColor = '#22c55e';
			modal.barFill.style.width = '100%';
			modal.barFill.style.background = '#22c55e';
			modal.msgEl.textContent = _('全部校验通过！正在刷写固件并重启路由器...');
			modal.tipEl.textContent = _('正在持续探测后台启动状态，重启完成后页面会自动刷新，请勿断电。');
			modal.btnProbeNow.style.display = 'none';
			modal.closeBtn.style.display = 'none';

			var sawDisconnect = false;

			modal.btnProbeNow.onclick = function() {
				waitReconnect(modal, 60);
			};

			function scheduleNext() {
				if (modal.closed)
					return;
				modal.probeId = window.setTimeout(probeOnce, 2500);
			}

			function probeOnce() {
				if (modal.closed)
					return;
				var elapsedSec = Math.floor((Date.now() - modal.startTs) / 1000);
				if (elapsedSec >= 45)
					modal.btnReloadNow.style.display = '';
				if (elapsedSec >= maxWaitSec) {
					modal.spinner.style.animation = 'none';
					modal.spinner.style.borderTopColor = '#f59e0b';
					modal.barFill.style.background = '#f59e0b';
					modal.msgEl.textContent = _('等待超时，暂未检测到路由器后台响应');
					modal.tipEl.textContent = _('路由器可能仍在启动中、已更换 IP 或本机网络未恢复，可点击重新检测或手动刷新。');
					modal.btnProbeNow.style.display = '';
					modal.btnReloadNow.style.display = '';
					modal.closeBtn.style.display = '';
					return;
				}

				fetchWithTimeout('/luci-static/resources/eayota.js?_t=' + Date.now(), 3000).then(function(r) {
					if (modal.closed)
						return;
					if (r && r.status >= 200 && r.status < 500) {
						if (sawDisconnect || elapsedSec >= 35) {
							fetchWithTimeout(window.location.pathname + '?_t=' + Date.now(), 3000).then(function(lr) {
								if (modal.closed)
									return;
								if (lr && lr.status < 500) {
									modal.stopTimers();
									modal.msgEl.textContent = _('路由器后台已重启就绪，正在刷新页面...');
									modal.tipEl.textContent = _('即将自动跳转至更新页面。');
									window.setTimeout(function() {
										window.location.href = window.location.pathname;
									}, 1500);
								} else {
									scheduleNext();
								}
							}).catch(function() {
								scheduleNext();
							});
						} else {
							modal.tipEl.textContent = _('正在写入固件并准备重启...');
							scheduleNext();
						}
					} else {
						sawDisconnect = true;
						modal.tipEl.textContent = _('路由器正在重启中，检测到连接断开，正在持续探测后台启动...');
						scheduleNext();
					}
				}).catch(function() {
					if (modal.closed)
						return;
					sawDisconnect = true;
					modal.tipEl.textContent = _('路由器正在重启中，检测到连接断开，正在持续探测后台启动...');
					scheduleNext();
				});
			}

			probeOnce();
		}

		function pollProgress(modal) {
			if (state.polling)
				return;
			state.polling = true;
			progressBox.style.display = 'none';
			var startedAt = Date.now();
			var lastChangeAt = Date.now();
			var lastSig = '';
			var lastPct = 0;
			var lastPhase = '';
			var failCount = 0;

			function failModal(msg, tip) {
				state.polling = false;
				modal.stopTimers();
				modal.spinner.style.animation = 'none';
				modal.spinner.style.borderTopColor = '#ef4444';
				modal.barFill.style.background = '#ef4444';
				modal.msgEl.textContent = msg;
				modal.tipEl.textContent = tip || _('升级已安全中止，当前系统未受任何影响。');
				modal.closeBtn.style.display = '';
				btnUpgrade.disabled = false;
				btnCheck.disabled = false;
			}

			function tick() {
				if (modal.closed) {
					state.polling = false;
					return;
				}
				callOtaStatus().then(function(st) {
					if (modal.closed) {
						state.polling = false;
						return;
					}
					failCount = 0;
					var phase = (st && st.phase) ? st.phase : 'idle';
					var pct = (st && typeof st.percent === 'number') ? st.percent : 0;
					var msg = (st && st.message) ? st.message : _('正在执行...');
					var stTs = (st && typeof st.ts === 'number') ? st.ts : 0;
					var sig = phase + '|' + pct + '|' + msg + '|' + stTs;

					if (sig !== lastSig) {
						lastSig = sig;
						lastChangeAt = Date.now();
					}
					lastPct = pct;
					lastPhase = phase;

					if (phase === 'idle') {
						if (Date.now() - startedAt > 8000) {
							failModal(_('后台升级任务未能成功启动'), _('请关闭弹窗后重试，或检查路由器 /tmp/eay-ota/upgrade.log。'));
							return;
						}
						window.setTimeout(tick, 1000);
						return;
					}

					modal.msgEl.textContent = msg + ' (' + pct + '%)';
					modal.barFill.style.width = pct + '%';

					if (phase === 'error') {
						failModal(msg + ' (' + pct + '%)', _('升级已安全中止，当前系统未受任何影响。'));
						return;
					}
					if (phase === 'flashing') {
						state.polling = false;
						waitReconnect(modal, 180);
						return;
					}
					if (Date.now() - lastChangeAt > 30000) {
						modal.tipEl.textContent = _('当前步骤耗时较长或后台响应变慢，可继续等待或点击关闭排查。');
						modal.closeBtn.style.display = '';
					}
					window.setTimeout(tick, 1000);
				}).catch(function() {
					if (modal.closed) {
						state.polling = false;
						return;
					}
					failCount++;
					if (failCount >= 2) {
						if (lastPct >= 75 || lastPhase === 'flashing') {
							state.polling = false;
							waitReconnect(modal, 180);
						} else {
							modal.spinner.style.animation = 'none';
							modal.spinner.style.borderTopColor = '#f59e0b';
							modal.msgEl.textContent = _('与路由器后台通信中断');
							modal.tipEl.textContent = _('请确认网络连接是否正常，可手动刷新页面或关闭弹窗后重新检查。');
							modal.btnReloadNow.style.display = '';
							modal.closeBtn.style.display = '';
							state.polling = false;
						}
						return;
					}
					window.setTimeout(tick, 1500);
				});
			}
			tick();
		}

		btnCheck.addEventListener('click', function() {
			doCheck();
		});

		btnSaveMirror.addEventListener('click', function() {
			btnSaveMirror.disabled = true;
			callOtaSetConfig(
				mirrorInput.value.trim(),
				kernelOnlyCheckbox.checked,
				cloudInput.value.trim(),
				autoUpdateCheckbox.checked,
				autoPolicySelect.value,
				autoHourSelect.value,
				autoWeekdaySelect.value
			).then(function() {
				ui.addNotification(null, E('p', _('OTA 设置已保存（定时任务已同步）')), 'info');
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
			var verLabel = 'Linux ' + res.remote_kernel + (res.remote_openwrt_ver ? ' · OpenWrt ' + res.remote_openwrt_ver : '');
			var msg = '确认在线更新至 ' + verLabel + '？\n' +
				(keep ? '将保留当前所有配置，升级完成后路由器会自动重启。' : '注意：已取消保留配置，升级后将恢复出厂默认配置！');
			if (state.info && state.info.root_fstype === 'ext4') {
				msg += '\n提示：检测到当前为 ext4 根分区，将跨格式升级为 squashfs，建议先点击页面上方的「生成备份」留底。';
			}
			if (!window.confirm(msg))
				return;

			btnUpgrade.disabled = true;
			btnCheck.disabled = true;
			var modal = showUpgradeModal(_('正在启动后台升级任务... (5%)'));
			callOtaUpgrade(keep, false).then(function() {
				pollProgress(modal);
			}).catch(function(err) {
				modal.stopTimers();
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
				autoUpdateCheckbox.checked = (info.auto_update === true);
				autoPolicySelect.value = (info.auto_update_policy === 'all') ? 'all' : 'system';
				autoHourSelect.value = (info.auto_update_hour !== undefined && info.auto_update_hour !== '') ? String(info.auto_update_hour) : '4';
				autoWeekdaySelect.value = (info.auto_update_weekday !== undefined && info.auto_update_weekday !== '') ? String(info.auto_update_weekday) : '*';
				if (info.last_auto_log) {
					autoStatusHint.style.display = '';
					autoStatusHint.textContent = '最近自动检查：' + info.last_auto_log;
				}
				callOtaStatus().then(function(st) {
					var activePhase = st && st.phase;
					if (activePhase === 'checking' || activePhase === 'downloading' || activePhase === 'checksum' || activePhase === 'testing' || activePhase === 'flashing') {
						btnUpgrade.disabled = true;
						btnCheck.disabled = true;
						var modal = showUpgradeModal(st.message || _('正在执行在线更新...'));
						if (activePhase === 'flashing') {
							waitReconnect(modal, 180);
						} else {
							pollProgress(modal);
						}
					}
				}).catch(function() {});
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
