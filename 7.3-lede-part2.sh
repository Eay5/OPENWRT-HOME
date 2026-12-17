#!/bin/bash
# LEDE + Linux 7.3 独立 Part 2 脚本 (完全独立，不依赖 ImmortalWrt 公共脚本)
set -euo pipefail

target_kernel_series="7.3"
target_default_ip="192.168.0.233"
target_hostname="EAY-Proxy"

echo "=== [LEDE 7.3 Part 2] 应用基础系统配置 (遵循 LEDE 官方 CONFIG_TESTING_KERNEL=y 启用 7.3) ==="

# 1. 不强行篡改 target/linux/x86/Makefile 的 KERNEL_PATCHVER，保持 LEDE 原生 KERNEL_PATCHVER:=6.18 与 KERNEL_TESTING_PATCHVER:=7.3，
#    由 .config 中的 CONFIG_TESTING_KERNEL=y 按 LEDE 官方规范自动启用 Linux 7.3 测试内核。

# 1.1 修复 LEDE 上游 netdevices.mk 在 Linux 7.3 下遗漏 kmod-phy-realtek 对 kmod-phy-package (phy_package.ko) 的依赖
if [ -f package/kernel/linux/modules/netdevices.mk ]; then
    sed -i 's/DEPENDS:=+kmod-libphy +kmod-hwmon-core$/DEPENDS:=+kmod-libphy +kmod-hwmon-core +(LINUX_6_18||LINUX_7_3):kmod-phy-package/' package/kernel/linux/modules/netdevices.mk
fi

# 2. 修改默认后台 IP、主机名、时区与中国 NTP 授时
sed -i "s/192\\.168\\.1\\.1/${target_default_ip}/g" package/base-files/files/bin/config_generate
sed -i "s/hostname='OpenWrt'/hostname='${target_hostname}'/g" package/base-files/files/bin/config_generate
sed -i "s/hostname='LEDE'/hostname='${target_hostname}'/g" package/base-files/files/bin/config_generate
sed -i "s/timezone='UTC'/timezone='CST-8'/g" package/base-files/files/bin/config_generate
sed -i "s/zonename='UTC'/zonename='Asia\/Shanghai'/g" package/base-files/files/bin/config_generate
sed -i "s/'0.openwrt.pool.ntp.org'/'ntp.aliyun.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'1.openwrt.pool.ntp.org'/'time1.cloud.tencent.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'2.openwrt.pool.ntp.org'/'time.apple.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'3.openwrt.pool.ntp.org'/'time.windows.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true

# 3. 适配 LEDE 的 default-settings (清空默认 root 密码、确保中文界面与 Argon 默认主题)
lede_default_settings="package/lean/default-settings/files/zzz-default-settings"
if [ -f "${lede_default_settings}" ]; then
    sed -i '/CYXluq4wUazHjmCDBCqXF/d' "${lede_default_settings}" 2>/dev/null || true
    sed -i "s/timezone='UTC'/timezone='CST-8'/g" "${lede_default_settings}" 2>/dev/null || true
    sed -i "s/zonename='UTC'/zonename='Asia\/Shanghai'/g" "${lede_default_settings}" 2>/dev/null || true
fi

sed -i 's/luci-theme-bootstrap/luci-theme-argon/g' feeds/luci/collections/luci/Makefile 2>/dev/null || true
sed -i "s/option lang 'auto'/option lang 'zh_cn'/g" feeds/luci/modules/luci-base/root/etc/config/luci 2>/dev/null || true
sed -i "s/option lang 'auto'/option lang 'zh_cn'/g" package/feeds/luci/luci-base/root/etc/config/luci 2>/dev/null || true

# 4. 检测精确内核版本并输出摘要
kernel_file="include/kernel-${target_kernel_series}"
[ ! -f "${kernel_file}" ] && kernel_file="target/linux/generic/kernel-${target_kernel_series}"
kernel_ver="${target_kernel_series}"
if [ -f "${kernel_file}" ]; then
    k_pat="${target_kernel_series//./\\.}"
    k_sub="$(sed -nE "s/^LINUX_VERSION-${k_pat}[[:space:]]*[:?]?=[[:space:]]*//p" "${kernel_file}" | head -n 1 | tr -d '\r ')"
    [ -n "${k_sub}" ] && kernel_ver="${target_kernel_series}${k_sub}"
fi

echo ""
echo "======================================"
echo "LEDE Linux ${kernel_ver} configuration complete"
echo "======================================"
echo "  - Kernel      : ${kernel_ver}"
echo "  - Package Mgr : OPKG (LEDE Native)"
echo "  - Default IP  : ${target_default_ip}"
echo "  - Hostname    : ${target_hostname}"
echo "  - Theme       : Argon"
echo "  - Proxy Stack : HomeProxy (Sing-box) + SmartDNS"
echo "======================================"
