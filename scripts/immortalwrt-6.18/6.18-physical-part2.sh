#!/bin/bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
source "${repo_root}/scripts/common/common-proxy-verification.sh"

target_kernel_series="6.18"
target_default_ip="192.168.1.1"
target_hostname="EAY-core"

# 安装 physical 构建专用覆盖文件。
# 这里统一复制 physical-files/ 下的内容，避免 Intel 优化脚本和首启网口规则散落在多个位置单独处理。
install_physical_overlay_files() {
    local source_dir="${repo_root}/overlays/physical"
    local target_dir="files"

    if [ ! -d "${source_dir}" ]; then
        echo "Missing physical overlay directory: ${source_dir}" >&2
        exit 1
    fi

    mkdir -p "${target_dir}"
    cp -a "${source_dir}/." "${target_dir}/"
    # 移除静态 network 模板，交由 board.d/99-default_network 首启按实际物理网口数自动划分 (eth0=WAN, 其余=br-lan)
    rm -f "${target_dir}/etc/config/network" 2>/dev/null || true
    chmod +x "${target_dir}/etc/uci-defaults/99z-physical-pcdn-stack" "${target_dir}/etc/init.d/performance-mode" "${target_dir}/etc/board.d/99-default_network" "${target_dir}/etc/hotplug.d/iface/95-iptv-udpxy" "${target_dir}/etc/hotplug.d/iface/99-physical-nic-tuning" "${target_dir}/usr/libexec/rpcd/physical-sensors" "${target_dir}/usr/libexec/smartdns-dnsmasq-fallback.sh" "${target_dir}/usr/libexec/cake-traffic-logger.sh" 2>/dev/null || true
}

config_is_enabled() {
    local key="$1"

    grep -q "^${key}=y$" .config 2>/dev/null
}

join_by_comma() {
    local joined=""
    local item

    for item in "$@"; do
        [ -n "$item" ] || continue

        if [ -n "$joined" ]; then
            joined="${joined}, ${item}"
        else
            joined="${item}"
        fi
    done

    printf '%s\n' "${joined:-none detected}"
}

to_title_case() {
    local value="$1"

    echo "$value" | tr '-' ' ' | awk '{
        for (i = 1; i <= NF; i++) {
            $i = toupper(substr($i, 1, 1)) substr($i, 2)
        }
        print
    }'
}

detect_kernel_version() {
    local patchver
    local kernel_file
    local kernel_pattern
    local kernel_version

    patchver="$(sed -n 's/^KERNEL_PATCHVER:=//p' target/linux/x86/Makefile | head -n 1 | tr -d '\r')"
    [ -n "$patchver" ] || patchver="$target_kernel_series"

    kernel_file="include/kernel-${patchver}"
    [ ! -f "$kernel_file" ] && kernel_file="target/linux/generic/kernel-${patchver}"
    kernel_pattern="${patchver//./\\.}"
    kernel_version=""

    if [ -f "$kernel_file" ]; then
        kernel_version="$(sed -n "s/^LINUX_VERSION-${kernel_pattern}[[:space:]]*[:?]?=[[:space:]]*//p" "$kernel_file" | head -n 1 | tr -d '\r')"
    fi

    case "$kernel_version" in
        "")
            echo "$patchver"
            ;;
        .*)
            echo "${patchver}${kernel_version}"
            ;;
        [0-9]*)
            echo "${patchver}.${kernel_version}"
            ;;
        *)
            echo "$kernel_version"
            ;;
    esac
}

detect_default_ip() {
    local ip

    ip="$(grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' package/base-files/files/bin/config_generate 2>/dev/null | grep -v '^127\.' | head -n 1 || true)"
    echo "${ip:-unknown}"
}

detect_hostname() {
    local hostname

    hostname="$(sed -n "s/.*hostname='\([^']*\)'.*/\1/p" package/base-files/files/bin/config_generate 2>/dev/null | tail -n 1)"
    echo "${hostname:-unknown}"
}

detect_theme() {
    local theme_pkg

    theme_pkg="$(grep -oE '^CONFIG_PACKAGE_luci-theme-[^=]+=y$' .config 2>/dev/null | head -n 1 | sed -E 's/^CONFIG_PACKAGE_(luci-theme-[^=]+)=y$/\1/' || true)"

    if [ -z "$theme_pkg" ] && [ -f feeds/luci/collections/luci/Makefile ]; then
        theme_pkg="$(grep -oE 'luci-theme-[a-zA-Z0-9_-]+' feeds/luci/collections/luci/Makefile 2>/dev/null | head -n 1 || true)"
    fi

    if [ -z "$theme_pkg" ]; then
        echo "unknown"
        return
    fi

    to_title_case "${theme_pkg#luci-theme-}"
}

# 检测首启性能优化项，方便 Actions 日志直接看到 TCP 算法、IRQ 和网络队列设置是否进入配置。
detect_performance_defaults() {
    local items=()

    if [ -f files/etc/init.d/performance-mode ]; then
        items+=("governor/EPP performance")
    fi

    if config_is_enabled CONFIG_PACKAGE_irqbalance; then
        items+=("irqbalance")
    fi

    if [ -f files/etc/uci-defaults/99-system-performance ] && grep -q "packet_steering='1'" files/etc/uci-defaults/99-system-performance; then
        items+=("packet steering")
    fi

    if [ -f files/etc/init.d/performance-mode ] && grep -q 'rps_cpus' files/etc/init.d/performance-mode && grep -q 'xps_cpus' files/etc/init.d/performance-mode; then
        items+=("RPS/XPS")
    fi

    if [ -f files/etc/init.d/performance-mode ] && grep -q 'intel_pstate' files/etc/init.d/performance-mode; then
        items+=("Intel P-state/HWP")
    fi

    if [ -f files/etc/init.d/performance-mode ] && grep -q 'energy_perf_bias' files/etc/init.d/performance-mode; then
        items+=("Intel EPB 0")
    fi

    if [ -f files/etc/init.d/performance-mode ] && grep -q 'default_smp_affinity' files/etc/init.d/performance-mode; then
        items+=("IRQ affinity")
    fi

    if [ -f files/etc/uci-defaults/99-system-performance ] && grep -q "flow_offloading='1'" files/etc/uci-defaults/99-system-performance; then
        items+=("flow offload")
    fi

    if [ -f files/etc/init.d/performance-mode ] && grep -q 'rx-udp-gro-forwarding' files/etc/init.d/performance-mode; then
        items+=("UDP GRO")
    fi

    if config_is_enabled CONFIG_PACKAGE_kmod-tcp-bbr || { [ -f files/etc/init.d/performance-mode ] && grep -q 'tcp_congestion_control=bbr' files/etc/init.d/performance-mode; }; then
        items+=("BBR")
    fi

    if config_is_enabled CONFIG_PACKAGE_kmod-tcp-hybla; then
        items+=("Hybla")
    fi

    if config_is_enabled CONFIG_PACKAGE_kmod-tcp-scalable; then
        items+=("Scalable")
    fi

    join_by_comma "${items[@]}"
}

detect_proxy_stack() {
    if config_is_enabled CONFIG_PACKAGE_luci-app-homeproxy; then
        echo "HomeProxy (Sing-box)"
    else
        echo "not detected"
    fi
}

detect_enabled_apps() {
    local apps=()

    config_is_enabled CONFIG_PACKAGE_luci-app-homeproxy && apps+=("HomeProxy")
    config_is_enabled CONFIG_PACKAGE_luci-app-smartdns && apps+=("SmartDNS")
    config_is_enabled CONFIG_PACKAGE_adguardhome && apps+=("AdGuardHome")
    config_is_enabled CONFIG_PACKAGE_luci-app-sqm && apps+=("SQM-CAKE")
    config_is_enabled CONFIG_PACKAGE_luci-app-lucky && apps+=("Lucky")
    config_is_enabled CONFIG_PACKAGE_luci-app-dockerman && apps+=("Docker")
    config_is_enabled CONFIG_PACKAGE_luci-app-turboacc && apps+=("Turbo ACC")

    join_by_comma "${apps[@]}"
}

detect_nic_drivers() {
    local drivers=()

    config_is_enabled CONFIG_PACKAGE_kmod-e1000 && drivers+=("Intel e1000")
    config_is_enabled CONFIG_PACKAGE_kmod-e1000e && drivers+=("Intel e1000e")
    config_is_enabled CONFIG_PACKAGE_kmod-igb && drivers+=("Intel igb")
    config_is_enabled CONFIG_PACKAGE_kmod-ixgbe && drivers+=("Intel ixgbe 10G")
    config_is_enabled CONFIG_PACKAGE_kmod-igc && drivers+=("Intel igc 2.5G")
    config_is_enabled CONFIG_PACKAGE_kmod-r8125 && drivers+=("Realtek r8125 2.5G")
    config_is_enabled CONFIG_PACKAGE_kmod-r8126 && drivers+=("Realtek r8126 5G")
    config_is_enabled CONFIG_PACKAGE_kmod-r8169 && drivers+=("Realtek r8169")
    config_is_enabled CONFIG_PACKAGE_kmod-virtio-net && drivers+=("Virtio net")

    join_by_comma "${drivers[@]}"
}

# 检测当前 physical 配置保留的是哪一套 CPU 微码，避免 Intel 机型白带 AMD 微码包。
detect_cpu_firmware_profile() {
    local items=()

    config_is_enabled CONFIG_PACKAGE_intel-microcode && items+=("Intel microcode")
    config_is_enabled CONFIG_PACKAGE_amd64-microcode && items+=("AMD microcode")

    join_by_comma "${items[@]}"
}

# 检测与 x86 物理机硬件信息展示直接相关的组件，主要用于温度、CPU/PCI 信息页面。
detect_hardware_management() {
    local items=()

    config_is_enabled CONFIG_PACKAGE_lm-sensors && items+=("lm-sensors")
    config_is_enabled CONFIG_PACKAGE_autocore && items+=("autocore")

    join_by_comma "${items[@]}"
}

# 检测物理机磁盘管理能力，直接对应 SMART 和硬盘温度页面。
detect_storage_management() {
    local items=()

    config_is_enabled CONFIG_PACKAGE_smartmontools && items+=("SMART")
    config_is_enabled CONFIG_PACKAGE_smartmontools-drivedb && items+=("SMART drive DB")
    config_is_enabled CONFIG_PACKAGE_kmod-hwmon-drivetemp && items+=("drive temperature")

    join_by_comma "${items[@]}"
}

# 检测首启网口划分规则是否已经注入到 physical 固件覆盖层。
detect_firstboot_network_layout() {
    if [ -f files/etc/board.d/99-default_network ]; then
        echo "single NIC -> LAN static (${target_default_ip}); multi NIC -> eth0 WAN + others LAN"
    else
        echo "not installed"
    fi
}

echo "Applying basic settings..."

sed -i "s/192\\.168\\.1\\.1/${target_default_ip}/g" package/base-files/files/bin/config_generate
sed -i "s/KERNEL_PATCHVER:=.*/KERNEL_PATCHVER:=${target_kernel_series}/g" target/linux/x86/Makefile

# Clear default root password (ImmortalWrt default-settings path)
sed -i 's/$1$V4UetPzk$CYXluq4wUazHjmCDBCqXF.//g' package/emortal/default-settings/files/99-default-settings 2>/dev/null || true
sed -i 's/luci-theme-bootstrap/luci-theme-argon/g' feeds/luci/collections/luci/Makefile 2>/dev/null || true
sed -i "s/hostname='ImmortalWrt'/hostname='${target_hostname}'/g" package/base-files/files/bin/config_generate
sed -i "s/hostname='OpenWrt'/hostname='${target_hostname}'/g" package/base-files/files/bin/config_generate
sed -i "s/option lang 'auto'/option lang 'zh_cn'/g" feeds/luci/modules/luci-base/root/etc/config/luci 2>/dev/null || true
sed -i "s/option lang 'auto'/option lang 'zh_cn'/g" package/feeds/luci/luci-base/root/etc/config/luci 2>/dev/null || true

# 固化系统默认时区为中国上海时间 (CST-8, Asia/Shanghai) 与国内高速 NTP 授时服务
sed -i "s/timezone='UTC'/timezone='CST-8'/g" package/base-files/files/bin/config_generate
sed -i "s/zonename='UTC'/zonename='Asia\/Shanghai'/g" package/base-files/files/bin/config_generate
sed -i "s/'0.openwrt.pool.ntp.org'/'ntp.aliyun.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'1.openwrt.pool.ntp.org'/'time1.cloud.tencent.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'2.openwrt.pool.ntp.org'/'time.apple.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/'3.openwrt.pool.ntp.org'/'time.windows.com'/g" package/base-files/files/bin/config_generate 2>/dev/null || true
sed -i "s/timezone='UTC'/timezone='CST-8'/g" package/emortal/default-settings/files/99-default-settings 2>/dev/null || true
sed -i "s/zonename='UTC'/zonename='Asia\/Shanghai'/g" package/emortal/default-settings/files/99-default-settings 2>/dev/null || true

# 启用亚洲时区数据包支持
echo "CONFIG_PACKAGE_zoneinfo-core=y" >> .config
echo "CONFIG_PACKAGE_zoneinfo-asia=y" >> .config

# 彻底移除 hd-idle 硬盘休眠相关包，禁止编译并禁止安装其 apk
sed -i '/CONFIG_PACKAGE_.*hd-idle/d' .config 2>/dev/null || true
echo "# CONFIG_PACKAGE_hd-idle is not set" >> .config
echo "# CONFIG_PACKAGE_luci-app-hd-idle is not set" >> .config
echo "# CONFIG_PACKAGE_luci-i18n-hd-idle-zh-cn is not set" >> .config

install_physical_overlay_files

source "${repo_root}/scripts/common/common-branding.sh"
apply_firmware_branding "EAY-Core" "${target_hostname}" "${repo_root}"

echo "Basic settings applied."
verify_proxy_stack "${target_kernel_series}" "1"

kernel_display="$(detect_kernel_version)"
default_ip_display="$(detect_default_ip)"
hostname_display="$(detect_hostname)"
theme_display="$(detect_theme)"
performance_display="$(detect_performance_defaults)"
proxy_stack_display="$(detect_proxy_stack)"
apps_display="$(detect_enabled_apps)"
nic_drivers_display="$(detect_nic_drivers)"
cpu_firmware_display="$(detect_cpu_firmware_profile)"
hardware_management_display="$(detect_hardware_management)"
storage_management_display="$(detect_storage_management)"
firstboot_network_layout_display="$(detect_firstboot_network_layout)"

echo ""
echo "======================================"
echo "ImmortalWrt ${kernel_display} configuration complete"
echo "======================================"
echo "  - Kernel: ${kernel_display}"
echo "  - Default IP: ${default_ip_display}"
echo "  - Hostname: ${hostname_display}"
echo "  - Theme: ${theme_display}"
echo "  - NIC drivers: ${nic_drivers_display}"
echo "  - CPU firmware: ${cpu_firmware_display}"
echo "  - Hardware management: ${hardware_management_display}"
echo "  - Storage management: ${storage_management_display}"
echo "  - First-boot NIC layout: ${firstboot_network_layout_display}"
echo "  - Performance defaults: ${performance_display}"
echo "  - Proxy stack: ${proxy_stack_display}"
echo "  - Apps: ${apps_display}"
echo "======================================"
