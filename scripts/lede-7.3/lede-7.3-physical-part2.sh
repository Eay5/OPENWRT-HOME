#!/bin/bash
# LEDE 7.3 x86 物理机版 (Intel/RTL 2.5G/5G/10G) 独立 Part 2 脚本
set -euo pipefail

target_default_ip="192.168.1.1"
target_hostname="EAY-core"

echo "=== [LEDE 7.3 Physical Part 2] 应用物理机基础配置与多网口首启划分 ==="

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

# 同步 physical-files/ 物理机实战覆盖层（含 PCDN nftables 钩子、AdGuard Home 零缓存配置、99z-physical-pcdn-stack、powersave HWP 调速与 sysctl）
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
if [ -d "${repo_root}/overlays/physical" ]; then
    mkdir -p files
    cp -a "${repo_root}/overlays/physical/." files/
    chmod +x files/etc/uci-defaults/99z-physical-pcdn-stack files/etc/init.d/performance-mode files/etc/init.d/dns-preload files/etc/board.d/99-default_network files/etc/hotplug.d/iface/95-iptv-udpxy files/etc/hotplug.d/iface/99-physical-nic-tuning files/usr/libexec/rpcd/physical-sensors files/usr/libexec/smartdns-dnsmasq-fallback.sh files/usr/libexec/cake-traffic-logger.sh 2>/dev/null || true
fi

# 彻底移除 hd-idle 硬盘休眠相关包
sed -i '/CONFIG_PACKAGE_.*hd-idle/d' .config 2>/dev/null || true
echo "# CONFIG_PACKAGE_hd-idle is not set" >> .config
echo "# CONFIG_PACKAGE_luci-app-hd-idle is not set" >> .config
echo "# CONFIG_PACKAGE_luci-i18n-hd-idle-zh-cn is not set" >> .config

# 多网口物理机首启自动划分：单口设为 LAN，多口将 eth0 划为 WAN 其余划为 LAN
rm -f files/etc/config/network 2>/dev/null || true
mkdir -p files/etc/board.d
cat << 'BOARD_EOF' > files/etc/board.d/99-default_network
#!/bin/sh
. /lib/functions/uci-defaults.sh
board_config_update
nics=""
for d in /sys/class/net/eth*; do
	[ -d "$d" ] || continue
	nics="${nics} ${d##*/}"
done
nics="$(echo "$nics" | xargs)"
set -- $nics
if [ $# -le 1 ]; then
	ucidef_set_interface_lan "${1:-eth0}"
else
	wan_nic="$1"
	shift
	ucidef_set_interfaces_lan_wan "$*" "$wan_nic"
fi
board_config_flush
exit 0
BOARD_EOF
chmod +x files/etc/board.d/99-default_network

source "${repo_root}/scripts/common/common-branding.sh"
apply_firmware_branding "EAY-Core" "${target_hostname}" "${repo_root}"

echo "LEDE 7.3 Physical Part 2 completed (IP=${target_default_ip}, Hostname=${target_hostname})."
