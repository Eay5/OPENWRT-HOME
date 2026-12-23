#!/bin/bash
# LEDE 7.3 HomeProxy VM 版 独立 Part 2 脚本
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
target_default_ip="192.168.0.233"
target_hostname="EAY-proxy"

echo "=== [LEDE 7.3 HomeProxy Part 2] 应用基础系统配置 ==="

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

source "${repo_root}/scripts/common/common-branding.sh"
apply_firmware_branding "EAY-Proxy" "${target_hostname}" "${repo_root}"

echo "LEDE 7.3 HomeProxy Part 2 completed (IP=${target_default_ip}, Hostname=${target_hostname})."
