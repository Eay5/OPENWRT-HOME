#!/bin/sh
# HomeProxy <-> SmartDNS 动态上游联动脚本
# - HomeProxy 开启（bypass_mainland_china/custom/global）时：自动移除 SmartDNS 回退配置，由 HomeProxy (:5333) 独占接管 dnsmasq（零抢答、零泄漏）
# - HomeProxy 关闭或未选节点时：自动写入 /tmp/dnsmasq.d/zz-smartdns-fallback.conf，使链路无缝切回 AdGuardHome (:53) -> dnsmasq (:5354) -> SmartDNS (:653)

DNSMASQ_CONF_DIR="$(uci -q get dhcp.@dnsmasq[0].confdir 2>/dev/null || echo /tmp/dnsmasq.d)"
[ -n "$DNSMASQ_CONF_DIR" ] || DNSMASQ_CONF_DIR="/tmp/dnsmasq.d"
FALLBACK_FILE="${DNSMASQ_CONF_DIR}/zz-smartdns-fallback.conf"
HP_REDIRECT_FILE="${DNSMASQ_CONF_DIR}/dnsmasq-homeproxy.d/redirect-dns.conf"
HP_INIT="/etc/init.d/homeproxy"

enable_fallback() {
	local sd_enabled sd_port expected current
	sd_enabled="$(uci -q get smartdns.@smartdns[0].enabled 2>/dev/null || echo 0)"
	if [ "$sd_enabled" != "1" ]; then
		if [ -f "$FALLBACK_FILE" ]; then
			rm -f "$FALLBACK_FILE"
			return 0
		fi
		return 2
	fi

	sd_port="$(uci -q get smartdns.@smartdns[0].port 2>/dev/null || echo 653)"
	[ -n "$sd_port" ] || sd_port="653"

	mkdir -p "$DNSMASQ_CONF_DIR"
	expected="$(printf '# Auto-managed by smartdns-dnsmasq-fallback.sh (active when HomeProxy is stopped)\nno-poll\nno-resolv\nserver=127.0.0.1#%s\n' "$sd_port")"
	if [ -f "$FALLBACK_FILE" ]; then
		current="$(cat "$FALLBACK_FILE" 2>/dev/null)"
		if [ "$current" = "$expected" ]; then
			return 2
		fi
	fi

	printf '%s\n' "$expected" > "$FALLBACK_FILE"
	return 0
}

disable_fallback() {
	if [ -f "$FALLBACK_FILE" ]; then
		rm -f "$FALLBACK_FILE"
		return 0
	fi
	return 2
}

sync_fallback() {
	if [ -s "$HP_REDIRECT_FILE" ] && pidof sing-box >/dev/null 2>&1; then
		if disable_fallback; then
			/etc/init.d/dnsmasq restart >/dev/null 2>&1
		fi
	else
		if enable_fallback; then
			/etc/init.d/dnsmasq restart >/dev/null 2>&1
		fi
	fi
}

patch_homeproxy() {
	[ -f "$HP_INIT" ] || return 0
	grep -q 'smartdns-dnsmasq-fallback.sh' "$HP_INIT" 2>/dev/null && return 0

	local tmp_file="/tmp/homeproxy.init.patched.$$"
	awk '
	/if \[ "\$outbound_node" = "nil" \] && \[ "\$server_enabled" = "0" \]; then/ {
		print
		print "\t\t[ -x /usr/libexec/smartdns-dnsmasq-fallback.sh ] && /usr/libexec/smartdns-dnsmasq-fallback.sh sync"
		next
	}
	/redirect-dns\.conf"/ && /cat / {
		print "\t\t\t[ -x /usr/libexec/smartdns-dnsmasq-fallback.sh ] && /usr/libexec/smartdns-dnsmasq-fallback.sh disable"
		print
		next
	}
	/rm -rf "\$DNSMASQ_DIR\/\.\.\/dnsmasq-homeproxy\.conf"/ {
		print
		print "\t[ -x /usr/libexec/smartdns-dnsmasq-fallback.sh ] && /usr/libexec/smartdns-dnsmasq-fallback.sh enable"
		next
	}
	{ print }
	' "$HP_INIT" > "$tmp_file"

	if grep -q 'smartdns-dnsmasq-fallback.sh' "$tmp_file" 2>/dev/null && sh -n "$tmp_file" 2>/dev/null; then
		mv -f "$tmp_file" "$HP_INIT"
		chmod +x "$HP_INIT"
	else
		rm -f "$tmp_file"
		return 1
	fi
}

case "${1:-sync}" in
	enable)
		enable_fallback
		;;
	disable)
		disable_fallback
		;;
	sync)
		sync_fallback
		;;
	patch-homeproxy)
		patch_homeproxy
		;;
	*)
		echo "Usage: $0 {enable|disable|sync|patch-homeproxy}" >&2
		exit 1
		;;
esac
