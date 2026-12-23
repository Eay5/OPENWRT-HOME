#!/bin/bash
# LEDE 7.3 HONK (eBPF) 版 独立 Part 2 脚本
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
target_default_ip="192.168.0.233"
target_hostname="EAY-honk"

echo "=== [LEDE 7.3 HONK Part 2] 应用基础系统与 HONK eBPF 专属调优 ==="

sed -i "s/192\\.168\\.1\\.1/${target_default_ip}/g" package/base-files/files/bin/config_generate
sed -i "s/hostname='OpenWrt'/hostname='${target_hostname}'/g" package/base-files/files/bin/config_generate
sed -i "s/hostname='LEDE'/hostname='${target_hostname}'/g" package/base-files/files/bin/config_generate
sed -i "s/timezone='UTC'/timezone='CST-8'/g" package/base-files/files/bin/config_generate
sed -i "s/zonename='UTC'/zonename='Asia\/Shanghai'/g" package/base-files/files/bin/config_generate
sed -i "s/'0.openwrt.pool.ntp.org'/'ntp.aliyun.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'1.openwrt.pool.ntp.org'/'time1.cloud.tencent.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'2.openwrt.pool.ntp.org'/'time.apple.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'3.openwrt.pool.ntp.org'/'time.windows.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true

lede_default_settings="package/lean/default-settings/files/zzz-default-settings"
if [ -f "${lede_default_settings}" ]; then
    sed -i '/CYXluq4wUazHjmCDBCqXF/d' "${lede_default_settings}" 2>/dev/null || true
    sed -i "s/timezone='UTC'/timezone='CST-8'/g" "${lede_default_settings}" 2>/dev/null || true
    sed -i "s/zonename='UTC'/zonename='Asia\/Shanghai'/g" "${lede_default_settings}" 2>/dev/null || true
fi

sed -i 's/luci-theme-bootstrap/luci-theme-argon/g' feeds/luci/collections/luci/Makefile 2>/dev/null || true
sed -i "s/option lang 'auto'/option lang 'zh_cn'/g" feeds/luci/modules/luci-base/root/etc/config/luci 2>/dev/null || true
sed -i "s/option lang 'auto'/option lang 'zh_cn'/g" package/feeds/luci/luci-base/root/etc/config/luci 2>/dev/null || true

# HONK 专属调优：关闭 flow_offloading 避免与 TC eBPF / nfqueue 冲突，扩容 dae0 队列
if [ -f "files/etc/uci-defaults/99-system-performance" ]; then
    sed -i "s/flow_offloading='1'/flow_offloading='0'/g" files/etc/uci-defaults/99-system-performance
fi
if [ -f "files/etc/init.d/performance-mode" ]; then
    sed -i 's/tun\*|singtun\*)/tun*|singtun*|dae*)/g' files/etc/init.d/performance-mode
fi

mkdir -p files/etc/modules.d files/etc/uci-defaults files/etc/hotplug.d/iface files/etc/honk
cat << 'EOF' > files/etc/modules.d/60-honk-ebpf
sch_ingress
cls_bpf
veth
nft_queue
nfnetlink_queue
EOF

cat << 'EOF' > files/etc/uci-defaults/98-honk-ebpf-init
#!/bin/sh
if [ -d /sys/fs/bpf ] && ! grep -q ' /sys/fs/bpf bpf ' /proc/mounts 2>/dev/null; then
	mount -t bpf bpf /sys/fs/bpf 2>/dev/null || true
fi
for mod in sch_ingress cls_bpf veth nft_queue nfnetlink_queue; do
	modprobe "$mod" 2>/dev/null || true
done
exit 0
EOF
chmod +x files/etc/uci-defaults/98-honk-ebpf-init

cat << 'EOF' > files/etc/uci-defaults/99z-honk-dns-link
#!/bin/sh
if uci -q get dhcp.@dnsmasq[0] >/dev/null 2>&1; then
	uci -q del dhcp.@dnsmasq[0].server 2>/dev/null || true
	uci -q add_list dhcp.@dnsmasq[0].server='127.0.0.1#6053'
	uci -q set dhcp.@dnsmasq[0].noresolv='1'
	uci -q commit dhcp
fi
lan_ip="$(uci -q get network.lan.ipaddr 2>/dev/null | awk '{print $1}' | cut -d/ -f1)"
[ -n "$lan_ip" ] || lan_ip="$(ip -4 -o addr show dev br-lan 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)"
if [ -n "$lan_ip" ]; then
	for f in /etc/honk/config.dae /etc/honk/system.dae; do
		[ -f "$f" ] && sed -i "s|listen:[[:space:]]*'[^']*:\([0-9][0-9]*\)'|listen: '${lan_ip}:\1'|g" "$f" 2>/dev/null || true
	done
	[ -f /etc/honk/system.dae ] && chmod 0600 /etc/honk/system.dae 2>/dev/null || true
fi
exit 0
EOF
chmod +x files/etc/uci-defaults/99z-honk-dns-link

cat << 'EOF' > files/etc/hotplug.d/iface/99-honk-listen-sync
#!/bin/sh
[ "$INTERFACE" = "lan" ] || exit 0
[ "$ACTION" = "ifup" ] || [ "$ACTION" = "ifupdate" ] || exit 0
lan_ip="$(uci -q get network.lan.ipaddr 2>/dev/null | awk '{print $1}' | cut -d/ -f1)"
[ -n "$lan_ip" ] || lan_ip="$(ip -4 -o addr show dev br-lan 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)"
[ -n "$lan_ip" ] || exit 0
changed=0
for f in /etc/honk/config.dae /etc/honk/system.dae; do
	[ -f "$f" ] || continue
	if grep -qE "listen:[[:space:]]*'127\.0\.0\.1:[0-9]+'" "$f" 2>/dev/null || \
	   (grep -qE "listen:[[:space:]]*'[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+'" "$f" 2>/dev/null && ! grep -q "listen: '${lan_ip}:" "$f" 2>/dev/null); then
		sed -i "s|listen:[[:space:]]*'[^']*:\([0-9][0-9]*\)'|listen: '${lan_ip}:\1'|g" "$f" 2>/dev/null && changed=1
	fi
done
[ -f /etc/honk/system.dae ] && chmod 0600 /etc/honk/system.dae 2>/dev/null || true
if [ "$changed" = "1" ] && pidof honk-core >/dev/null 2>&1; then
	/etc/init.d/honk reload >/dev/null 2>&1 || /etc/init.d/honk restart >/dev/null 2>&1 || true
fi
EOF
chmod +x files/etc/hotplug.d/iface/99-honk-listen-sync

# 注入与 ImmortalWrt 6.18 HONK 完全一致的黄金 config.dae 模板
cat << 'DAE_EOF' > files/etc/honk/config.dae
global {
    wan_interface: auto
    lan_interface: br-lan
    log_level: info
    dial_mode: domain++
    allow_insecure: false
    auto_config_kernel_parameter: true
    data_dir: '/etc/honk'
    log_file: ''
    tcp_check_url: 'https://www.gstatic.com/generate_204'
    tcp_check_http_method: HEAD
    udp_check_dns: dns.google.com:53, 8.8.8.8
    check_interval: 30s
    bootstrap_resolver: '223.5.5.5:53'
    store_subscribe: true
    nfqueue_enable: true
}

experimental {
    native_api {
        enabled: true
        listen: '192.168.0.233:9527'
        password_auth: true
        allow_anonymous_loopback: false
        config_write: true
        ui: '/usr/share/doona'
    }

    cache_file {
        enabled: true
    }
}

group {
    proxy {
        policy: min_moving_avg
    }
}

dns {
    upstream {
        smartdns: 'udp://127.0.0.1:6053' -> direct
        googledoh: 'https://8.8.8.8/dns-query?tls_server_name=dns.google' -> proxy
        cfdoh: 'https://1.1.1.1/dns-query?tls_server_name=cloudflare-dns.com' -> proxy
    }
    routing {
        request {
            qtype(https) -> reject
            qname(geosite: private) -> asis
            qname(geosite: cn, geosite: apple-cn, geosite: category-games@cn, geosite: steam@cn, geosite: category-ai-cn, geosite: onedrive) -> smartdns
            fallback: googledoh
        }
        response {
            upstream(smartdns) -> accept
            qname(geosite: private) -> accept
            ip(geoip: cn) -> accept
            !qname(geosite: cn) && ip(geoip: private) && !qname(geosite: private) -> reject
            fallback: accept
        }
    }
}

routing {
    pname(smartdns, AdGuardHome, mosdns, frpc) -> direct(must)
    pname(dnsmasq) && l4proto(udp) && dport(53) -> direct(must)
    pname(qbittorrent, transmission-daemon, aria2c) -> direct(must)
    dscp(4) -> direct(must)
    # honk:local-direct-begin
    # honk:local-direct-end
    dip(geoip: private) && !dport(53) -> direct(must)
    dip(geoip: cn) && !dport(53) -> direct(must)
    domain(geosite: private) -> direct
    domain(geosite: cn) -> direct
    domain(geosite: apple-cn) -> direct
    domain(geosite: category-games@cn) -> direct
    domain(geosite: steam@cn) -> direct
    domain(geosite: category-ai-cn) -> direct
    domain(geosite: onedrive) -> direct
    l4proto(udp) && dport(443) -> block
    fallback: proxy
}
DAE_EOF

for dae_path in package/openwrt-honk/honk/files/config.dae package/openwrt-honk/files/config.dae package/honk/files/config.dae; do
    [ -d "${dae_path%/*}" ] && cp -f files/etc/honk/config.dae "$dae_path"
done

for ctrl_path in package/openwrt-honk/honk/files/control.sh package/openwrt-honk/files/control.sh package/honk/files/control.sh; do
    if [ -f "$ctrl_path" ]; then
        sed -i 's|\*) config_error=nfqueue_runtime_unavailable; fail "honk-core 无法报告解析后的 nfqueue_enable，请更新 Honk 核心"; return 1 ;;|*) if grep -qE "nfqueue_enable:[[:space:]]*false" /etc/honk/config.dae /etc/honk/system.dae 2>/dev/null; then runtime_nfqueue_enable=false; else runtime_nfqueue_enable=true; fi ;;|g' "$ctrl_path"
    fi
done

source "${repo_root}/scripts/common/common-branding.sh"
apply_firmware_branding "EAY" "${target_hostname}" "${repo_root}"

echo "LEDE 7.3 HONK Part 2 completed (IP=${target_default_ip}, Hostname=${target_hostname})."
