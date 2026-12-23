#!/bin/bash
# LEDE 7.3 LUCKY 极简内网穿透版 独立 Part 2 脚本
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
target_default_ip="192.168.0.245"
target_hostname="EAY-lucky"

echo "=== [LEDE 7.3 LUCKY Part 2] 应用独立 Lucky 主机配置 ==="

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

# 仅使用 lucky-files/（含运行诊断与日志导出 + performance-mode），与代理固件隔离
rm -rf files
mkdir -p files/etc/sysctl.d files/etc/uci-defaults
if [ -d "${repo_root}/overlays/lucky" ]; then
    cp -a "${repo_root}/overlays/lucky/." files/
    chmod +x files/etc/init.d/performance-mode files/usr/bin/openwrt-diag 2>/dev/null || true
fi

cat << 'EOF' > files/etc/sysctl.d/99-lucky-inbound.conf
net.netfilter.nf_conntrack_max = 1048576
net.netfilter.nf_conntrack_acct = 0
net.netfilter.nf_conntrack_tcp_be_liberal = 1
net.netfilter.nf_conntrack_tcp_timeout_established = 7200
net.netfilter.nf_conntrack_tcp_timeout_close_wait = 15
net.netfilter.nf_conntrack_tcp_timeout_fin_wait = 15
net.netfilter.nf_conntrack_tcp_timeout_time_wait = 15
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 10
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_ecn = 2
net.ipv4.tcp_ecn_fallback = 1
net.ipv4.tcp_sack = 1
net.ipv4.tcp_dsack = 1
net.ipv4.tcp_comp_sack = 1
net.ipv4.udp_gro_forwarding = 1
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384
net.core.optmem_max = 131072
net.ipv4.ip_forward = 1
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_autocorking = 0
net.ipv4.tcp_no_metrics_save = 1
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 16384
net.core.netdev_max_backlog = 32768
net.ipv4.tcp_window_scaling = 1
net.ipv4.tcp_moderate_rcvbuf = 1
net.ipv4.tcp_rmem = 4096 262144 67108864
net.ipv4.tcp_wmem = 4096 262144 67108864
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.core.rmem_max = 67108864
net.core.wmem_max = 67108864
net.core.netdev_budget = 600
net.core.netdev_budget_usecs = 8000
vm.dirty_ratio = 20
vm.dirty_background_ratio = 5
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_base_mss = 1024
net.ipv4.tcp_notsent_lowat = 131072
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl = 15
net.ipv4.tcp_keepalive_probes = 5
fs.file-max = 2097152
fs.nr_open = 2097152
net.ipv6.conf.all.disable_ipv6 = 0
net.ipv6.conf.default.disable_ipv6 = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.ipv4.tcp_syncookies = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
kernel.panic = 10
kernel.panic_on_oops = 1
EOF

cat << 'EOF' > files/etc/uci-defaults/99-lucky-appliance
#!/bin/sh
uci -q show network.globals >/dev/null 2>&1 || uci set network.globals='globals'
uci -q set network.globals.packet_steering='0'
uci -q commit network

if uci -q get dhcp.lan >/dev/null 2>&1; then
    uci -q set dhcp.lan.ignore='1'
    uci -q set dhcp.lan.ra='disabled'
    uci -q set dhcp.lan.dhcpv6='disabled'
    uci -q set dhcp.lan.ndp='disabled'
    uci -q commit dhcp
fi
/etc/init.d/odhcpd stop >/dev/null 2>&1 || true
/etc/init.d/odhcpd disable >/dev/null 2>&1 || true
if uci -q get dhcp.@dnsmasq[0] >/dev/null 2>&1; then
    uci -q del dhcp.@dnsmasq[0].server 2>/dev/null || true
    uci -q add_list dhcp.@dnsmasq[0].server='223.5.5.5'
    uci -q add_list dhcp.@dnsmasq[0].server='119.29.29.29'
    uci -q set dhcp.@dnsmasq[0].cachesize='10000'
    uci -q set dhcp.@dnsmasq[0].dnsforwardmax='1024'
    uci -q set dhcp.@dnsmasq[0].min_cache_ttl='60'
    uci -q set dhcp.@dnsmasq[0].filter_aaaa='0'
    uci -q commit dhcp
fi
if uci -q get firewall.@zone[0] >/dev/null 2>&1; then
    uci -q set firewall.@zone[0].input='ACCEPT'
    uci -q set firewall.@zone[0].output='ACCEPT'
    uci -q set firewall.@zone[0].forward='ACCEPT'
fi
# DMZ/公网安全加固：仅允许局域网私网访问本机 SSH(22) 与 LuCI(80)，静默丢弃公网 IPv4/IPv6 扫描与暴力破解
uci -q set firewall.allow_lan_mgmt='rule'
uci -q set firewall.allow_lan_mgmt.name='Allow-LAN-SSH-LuCI'
uci -q set firewall.allow_lan_mgmt.src='lan'
uci -q del firewall.allow_lan_mgmt.src_ip 2>/dev/null || true
uci -q add_list firewall.allow_lan_mgmt.src_ip='192.168.0.0/16'
uci -q add_list firewall.allow_lan_mgmt.src_ip='10.0.0.0/8'
uci -q add_list firewall.allow_lan_mgmt.src_ip='172.16.0.0/12'
uci -q set firewall.allow_lan_mgmt.dest_port='22 80'
uci -q set firewall.allow_lan_mgmt.proto='tcp'
uci -q set firewall.allow_lan_mgmt.family='ipv4'
uci -q set firewall.allow_lan_mgmt.target='ACCEPT'

uci -q set firewall.block_wan_mgmt='rule'
uci -q set firewall.block_wan_mgmt.name='Block-WAN-SSH-LuCI'
uci -q set firewall.block_wan_mgmt.src='lan'
uci -q set firewall.block_wan_mgmt.dest_port='22 80'
uci -q set firewall.block_wan_mgmt.proto='tcp'
uci -q set firewall.block_wan_mgmt.family='ipv4'
uci -q set firewall.block_wan_mgmt.target='DROP'

uci -q set firewall.allow_lan6_mgmt='rule'
uci -q set firewall.allow_lan6_mgmt.name='Allow-LAN6-SSH-LuCI'
uci -q set firewall.allow_lan6_mgmt.src='lan'
uci -q del firewall.allow_lan6_mgmt.src_ip 2>/dev/null || true
uci -q add_list firewall.allow_lan6_mgmt.src_ip='fe80::/10'
uci -q add_list firewall.allow_lan6_mgmt.src_ip='fc00::/7'
uci -q set firewall.allow_lan6_mgmt.dest_port='22 80'
uci -q set firewall.allow_lan6_mgmt.proto='tcp'
uci -q set firewall.allow_lan6_mgmt.family='ipv6'
uci -q set firewall.allow_lan6_mgmt.target='ACCEPT'

uci -q set firewall.block_wan6_mgmt='rule'
uci -q set firewall.block_wan6_mgmt.name='Block-WAN6-SSH-LuCI'
uci -q set firewall.block_wan6_mgmt.src='lan'
uci -q set firewall.block_wan6_mgmt.dest_port='22 80'
uci -q set firewall.block_wan6_mgmt.proto='tcp'
uci -q set firewall.block_wan6_mgmt.family='ipv6'
uci -q set firewall.block_wan6_mgmt.target='DROP'
uci -q commit firewall

if uci -q get dropbear.@dropbear[0] >/dev/null 2>&1; then
    uci -q set dropbear.@dropbear[0].GatewayPorts='off'
    uci -q commit dropbear
fi
if uci -q get firewall.@defaults[0] >/dev/null 2>&1; then
    uci -q set firewall.@defaults[0].flow_offloading='1'
    uci -q set firewall.@defaults[0].flow_offloading_hw='0'
    uci -q set firewall.@defaults[0].forward='ACCEPT'
    uci -q set firewall.@defaults[0].syn_flood='0'
    uci -q commit firewall
fi
if uci -q get system.@system[0] >/dev/null 2>&1; then
    uci -q set system.@system[0].timezone='CST-8'
    uci -q set system.@system[0].zonename='Asia/Shanghai'
    uci -q set system.@system[0].log_size='512'
    uci -q set system.@system[0].log_buffer_size='512'
    uci -q set system.@system[0].conloglevel='4'
    uci -q set system.@system[0].cronloglevel='9'
    uci -q commit system
fi
echo "CST-8" > /etc/TZ 2>/dev/null || true
[ -x /etc/init.d/performance-mode ] && { /etc/init.d/performance-mode enable >/dev/null 2>&1 || true; /etc/init.d/performance-mode restart >/dev/null 2>&1 || true; }
[ -x /etc/init.d/irqbalance ] && { /etc/init.d/irqbalance enable >/dev/null 2>&1 || true; /etc/init.d/irqbalance restart >/dev/null 2>&1 || true; }
if uci -q get uhttpd.main >/dev/null 2>&1; then
    uci -q set uhttpd.main.max_requests='32'
    uci -q set uhttpd.main.max_connections='200'
    uci -q set uhttpd.main.redirect_https='0'
    uci -q set uhttpd.main.rfc1918_filter='0'
    uci -q commit uhttpd
fi
if uci -q get luci.sauth >/dev/null 2>&1; then
    uci -q set luci.sauth.sessiontime='86400'
    uci -q commit luci
fi
cat << 'WD_EOF' > /usr/bin/lucky-watchdog
#!/bin/sh
[ -z "$(pidof lucky)" ] && /etc/init.d/lucky start >/dev/null 2>&1
for p in lucky dnsmasq uhttpd; do
    for pid in $(pidof "$p" 2>/dev/null); do
        [ -w "/proc/$pid/oom_score_adj" ] && echo -900 >"/proc/$pid/oom_score_adj" 2>/dev/null || true
        renice -5 "$pid" >/dev/null 2>&1 || renice -n -5 -p "$pid" >/dev/null 2>&1 || true
    done
done
WD_EOF
chmod +x /usr/bin/lucky-watchdog
mkdir -p /etc/crontabs
touch /etc/crontabs/root
sed -i '/lucky-watchdog/d' /etc/crontabs/root 2>/dev/null || true
echo "*/5 * * * * /usr/bin/lucky-watchdog # lucky-watchdog" >> /etc/crontabs/root
/etc/init.d/cron enable >/dev/null 2>&1 || true
/etc/init.d/cron restart >/dev/null 2>&1 || true
sysctl -p /etc/sysctl.d/99-lucky-inbound.conf >/dev/null 2>&1 || true
exit 0
EOF
chmod +x files/etc/uci-defaults/99-lucky-appliance

source "${repo_root}/scripts/common/common-branding.sh"
apply_firmware_branding "EAY-Lucky" "${target_hostname}" "${repo_root}"

echo "LEDE 7.3 LUCKY Part 2 completed (IP=${target_default_ip}, Hostname=${target_hostname})."
