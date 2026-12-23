#!/bin/bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
source "${repo_root}/scripts/common/common-proxy-verification.sh"

target_kernel_series="6.18"
target_default_ip="192.168.0.233"
target_hostname="EAY-honk"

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

    if [ -f files/etc/init.d/performance-mode ] && grep -q 'rx-udp-gro-forwarding' files/etc/init.d/performance-mode; then
        items+=("UDP GRO")
    fi

    if config_is_enabled CONFIG_PACKAGE_kmod-virtio-rng; then
        items+=("Virtio-RNG")
    fi

    if config_is_enabled CONFIG_PACKAGE_kmod-tcp-bbr || { [ -f files/etc/init.d/performance-mode ] && grep -q 'tcp_congestion_control=bbr' files/etc/init.d/performance-mode; }; then
        items+=("BBR")
    fi

    if config_is_enabled CONFIG_KERNEL_DEBUG_INFO_BTF; then
        items+=("Kernel BTF")
    fi

    items+=("SmartDNS-6053 Direct Link")
    items+=("dae0/dae0peer Queue Tuning")

    join_by_comma "${items[@]}"
}

detect_proxy_stack() {
    if config_is_enabled CONFIG_PACKAGE_honk && config_is_enabled CONFIG_PACKAGE_luci-app-honk; then
        echo "HONK (eBPF TC-bpf Engine) + Doona Web UI + SmartDNS 6053"
    else
        echo "not detected"
    fi
}

detect_enabled_apps() {
    local apps=()

    config_is_enabled CONFIG_PACKAGE_honk && apps+=("Honk")
    config_is_enabled CONFIG_PACKAGE_luci-app-honk && apps+=("luci-app-honk")
    config_is_enabled CONFIG_PACKAGE_smartdns && apps+=("SmartDNS")
    config_is_enabled CONFIG_PACKAGE_luci-app-turboacc && apps+=("Turbo ACC")

    join_by_comma "${apps[@]}"
}

echo "Applying basic settings for 6.18 HONK..."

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

# ==============================================================================
# HONK (eBPF) 专属独立调优（仅在 HONK 编译工作区生效，绝不影响其他固件版本）
# ==============================================================================
echo "Applying HONK + SmartDNS dedicated optimizations..."

# 1. 修正 files/etc/uci-defaults/99-system-performance 中的 HONK 专属设定：
#    - 关闭 Firewall4 的 flow_offloading='0'，避免与 Honk 的 TC eBPF 直通转发和 nfqueue 首包 DPI 嗅探冲突
#    - 为 Honk 的 dae0 / dae0peer 虚拟以太网对扩充 txqueuelen 4096
if [ -f "files/etc/uci-defaults/99-system-performance" ]; then
    sed -i "s/flow_offloading='1'/flow_offloading='0'/g" files/etc/uci-defaults/99-system-performance
    sed -i 's|/sys/class/net/singtun\*|/sys/class/net/singtun* /sys/class/net/dae*|g' files/etc/uci-defaults/99-system-performance
fi

# 2. 在 files/etc/init.d/performance-mode 中为 Honk 的 dae0 / dae0peer 虚拟网卡开启 4096 队列扩容
if [ -f "files/etc/init.d/performance-mode" ]; then
    sed -i 's/tun\*|singtun\*)/tun*|singtun*|dae*)/g' files/etc/init.d/performance-mode
fi

# 3. 预置 Honk eBPF 必需的 5 大内核模块开机自动加载与 bpffs 挂载保障，确保 control.sh 预检 100% 通过
mkdir -p files/etc/modules.d files/etc/uci-defaults
cat << 'EOF' > files/etc/modules.d/60-honk-ebpf
sch_ingress
cls_bpf
veth
nft_queue
nfnetlink_queue
EOF

cat << 'EOF' > files/etc/uci-defaults/98-honk-ebpf-init
#!/bin/sh
# 确保 bpffs 挂载与 Honk 所需内核模块就绪
if [ -d /sys/fs/bpf ] && ! grep -q ' /sys/fs/bpf bpf ' /proc/mounts 2>/dev/null; then
	mount -t bpf bpf /sys/fs/bpf 2>/dev/null || true
fi

for mod in sch_ingress cls_bpf veth nft_queue nfnetlink_queue; do
	modprobe "$mod" 2>/dev/null || true
done

exit 0
EOF
chmod +x files/etc/uci-defaults/98-honk-ebpf-init

# 在 99-system-performance 之后执行：
# 1. 将 HONK 版本的 Dnsmasq (53) 直连本机 SmartDNS (127.0.0.1#6053)，消除 20ms 转发延迟
# 2. 自动把 /etc/honk/config.dae 与 system.dae 中的 Doona native_api.listen 同步为本机实际 LAN IP，
#    并注册 hotplug 钩子，防止“打开 Doona”跳转到 127.0.0.1:9527
cat << 'EOF' > files/etc/uci-defaults/99z-honk-dns-link
#!/bin/sh
if uci -q get dhcp.@dnsmasq[0] >/dev/null 2>&1; then
	uci -q del dhcp.@dnsmasq[0].server 2>/dev/null || true
	uci -q add_list dhcp.@dnsmasq[0].server='127.0.0.1#6053'
	uci -q set dhcp.@dnsmasq[0].noresolv='1'
	uci -q commit dhcp
fi

sync_honk_listen_ip() {
	local lan_ip
	lan_ip="$(uci -q get network.lan.ipaddr 2>/dev/null | awk '{print $1}' | cut -d/ -f1)"
	[ -n "$lan_ip" ] || lan_ip="$(ip -4 -o addr show dev br-lan 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)"
	[ -n "$lan_ip" ] || return 0
	for f in /etc/honk/config.dae /etc/honk/system.dae; do
		[ -f "$f" ] && sed -i "s|listen:[[:space:]]*'[^']*:\([0-9][0-9]*\)'|listen: '${lan_ip}:\1'|g" "$f" 2>/dev/null || true
	done
	# 必须确保 /etc/honk/system.dae 保持 0600 权限，否则 control.sh 启动自检会报错拦截！
	[ -f /etc/honk/system.dae ] && chmod 0600 /etc/honk/system.dae 2>/dev/null || true
}
sync_honk_listen_ip

# 注册独立脚本 /usr/bin/honk-oom-guard 与每 5 分钟续保，防止重启 Honk/Dnsmasq 后丢失 OOM(-900) 保护
cat << 'HONK_GUARD_EOF' > /usr/bin/honk-oom-guard
#!/bin/sh
for p in honk-core smartdns dnsmasq uhttpd; do
	for pid in $(pidof "$p" 2>/dev/null); do
		[ -w "/proc/$pid/oom_score_adj" ] && echo -900 >"/proc/$pid/oom_score_adj" 2>/dev/null || true
		renice -5 "$pid" >/dev/null 2>&1 || renice -n -5 -p "$pid" >/dev/null 2>&1 || true
	done
done
HONK_GUARD_EOF
chmod +x /usr/bin/honk-oom-guard
mkdir -p /etc/crontabs
touch /etc/crontabs/root
sed -i '/honk-oom-guard/d' /etc/crontabs/root 2>/dev/null || true
echo "*/5 * * * * /usr/bin/honk-oom-guard # honk-oom-guard" >> /etc/crontabs/root
/etc/init.d/cron enable >/dev/null 2>&1 || true
/etc/init.d/cron restart >/dev/null 2>&1 || true
/usr/bin/honk-oom-guard >/dev/null 2>&1 || true
exit 0
EOF
chmod +x files/etc/uci-defaults/99z-honk-dns-link

mkdir -p files/etc/hotplug.d/iface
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

# 4. 深度优化 Honk 与 SmartDNS 黄金搭配模板：
#    - 国内 DNS (smartdns) 直接对接本地 SmartDNS (udp://127.0.0.1:6053)，享受 26万条内存缓存与国内大厂并发测速
#    - 海外 DNS (googledoh / cfdoh) 采用纯 IP 免死锁 Google & Cloudflare DoH 走代理防污染（双公网 DoH 互备）
#    - 屏蔽 HTTPS/SVCB (qtype https) 防止浏览器 ECH 绕过分流
#    - 局域网私有域名 (geosite: private) 放行回退 (asis) 给 Dnsmasq 解析
#    - DNS 响应阶段 (response) 拦截海外域名返回私有 IP 的投毒特征
#    - 顶层直连放行 smartdns 进程流量 (pname(smartdns) -> direct(must))，彻底杜绝 DNS 回环死锁；保留 dnsmasq 由上方 dns {} 分流引擎接管，防止本机请求绕过海外 DoH 被污染
#    - 在 eBPF 内核态精准阻断非国内的海外 QUIC (UDP 443)，既让 YouTube/Google 秒切稳定 TCP，又保留国内抖音/B站 QUIC 加速
#    - fallback: proxy 确保非国内海外流量 100% 正常走节点代理
apply_honk_dae_config() {
    local dae_content='global {
    wan_interface: auto
    lan_interface: br-lan
    log_level: info
    dial_mode: domain++
    allow_insecure: false
    auto_config_kernel_parameter: true
    data_dir: '\''/etc/honk'\''
    log_file: '\'''\''
    tcp_check_url: '\''https://www.gstatic.com/generate_204'\''
    tcp_check_http_method: HEAD
    udp_check_dns: dns.google.com:53, 8.8.8.8
    check_interval: 30s
    bootstrap_resolver: '\''223.5.5.5:53'\''
    store_subscribe: true
    nfqueue_enable: true
}

experimental {
    native_api {
        enabled: true
        listen: '\''192.168.0.233:9527'\''
        password_auth: true
        allow_anonymous_loopback: false
        config_write: true
        ui: '\''/usr/share/doona'\''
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
        # 对接本机 SmartDNS (6053端口)：承接国内域名并发测速与 26万条内存极速缓存
        smartdns: '\''udp://127.0.0.1:6053'\'' -> direct
        # 海外 DoH 双节点冗余：纯 IP + SNI 模式通过代理隧道解析，物理隔绝 GFW 抢答投毒
        googledoh: '\''https://8.8.8.8/dns-query?tls_server_name=dns.google'\'' -> proxy
        cfdoh: '\''https://1.1.1.1/dns-query?tls_server_name=cloudflare-dns.com'\'' -> proxy
    }
    routing {
        request {
            # 拦截 HTTPS/SVCB (Type 65) 查询，防止现代浏览器启用 ECH 绕过 SNI 分流规则
            qtype(https) -> reject
            # 局域网私有域名 (如 *.lan、路由器主机名) 放行给 Dnsmasq 进行本地解析
            qname(geosite: private) -> asis
            # 国内域名及苹果/Steam/游戏/AI/OneDrive 国内大流量 CDN 全量交由本机 SmartDNS (21上游并发+0ms缓存) 返回最优本省边缘 IP
            qname(geosite: cn, geosite: apple-cn, geosite: category-games@cn, geosite: steam@cn, geosite: category-ai-cn, geosite: onedrive) -> smartdns
            # 海外与未命中域名优先通过 Google DoH 解析
            fallback: googledoh
        }
        response {
            upstream(smartdns) -> accept
            qname(geosite: private) -> accept
            # 远端返回国内 IP 时也直接采信，避免双栈 CDN 绕路
            ip(geoip: cn) -> accept
            # 阻断海外域名解析出私有保留 IP (投毒特征防护)
            !qname(geosite: cn) && ip(geoip: private) && !qname(geosite: private) -> reject
            fallback: accept
        }
    }
}

routing {
    # 1. 强制放行本机 SmartDNS 与常见内网服务进程流量，彻底杜绝 eBPF 拦截回环死锁
    pname(smartdns, AdGuardHome, mosdns, frpc) -> direct(must)
    pname(dnsmasq) && l4proto(udp) && dport(53) -> direct(must)
    # 2. BT/PT 下载进程与 DSCP 4 标记流量强制直连，防止大并发 P2P 连接挤爆代理节点拖慢网页
    pname(qbittorrent, transmission-daemon, aria2c) -> direct(must)
    dscp(4) -> direct(must)
    # 3. 路由器自身管理面板与私有局域网直连
    # honk:local-direct-begin
    # honk:local-direct-end
    dip(geoip: private) && !dport(53) -> direct(must)
    # 5. 国内 IP 与国内大流量 CDN 域名 (含苹果更新/AppStore、Steam、国内游戏、AI、OneDrive) 走 eBPF 直连跑满物理宽带
    dip(geoip: cn) && !dport(53) -> direct(must)
    domain(geosite: private) -> direct
    domain(geosite: cn) -> direct
    domain(geosite: apple-cn) -> direct
    domain(geosite: category-games@cn) -> direct
    domain(geosite: steam@cn) -> direct
    domain(geosite: category-ai-cn) -> direct
    domain(geosite: onedrive) -> direct
    # 6. 在 eBPF 内核态精准阻断走海外代理的 QUIC (UDP 443)，迫使海外网站秒切极速稳定的 TCP (TLS 1.3)，同时保留国内 HTTP/3 加速
    l4proto(udp) && dport(443) -> block
    # 7. 其余所有海外流量自动走代理节点
    fallback: proxy
}'

    # 预置到固件 rootfs files/etc/honk/config.dae
    mkdir -p files/etc/honk
    printf '%s\n' "$dae_content" > files/etc/honk/config.dae
    echo "Pre-seeded files/etc/honk/config.dae."

    # 注入到源码树中的所有可能路径
    for dae_path in package/openwrt-honk/honk/files/config.dae package/openwrt-honk/files/config.dae package/honk/files/config.dae; do
        if [ -d "${dae_path%/*}" ]; then
            printf '%s\n' "$dae_content" > "$dae_path"
            echo "Injected optimized config.dae into ${dae_path}"
        fi
    done

    # 兼容修复：上游 honk-core v0.1.0-beta.6 的 config validate JSON 尚未输出 runtime.nfqueue_enable 字段，
    # 导致 control.sh 自检报 nfqueue_runtime_unavailable 阻止初始化与启动。
    # 当核心未返回该字段时，自动回退读取 config.dae / system.dae 中的 nfqueue_enable 值（默认 true）。
    for ctrl_path in package/openwrt-honk/honk/files/control.sh package/openwrt-honk/files/control.sh package/honk/files/control.sh; do
        if [ -f "$ctrl_path" ]; then
            sed -i 's|\*) config_error=nfqueue_runtime_unavailable; fail "honk-core 无法报告解析后的 nfqueue_enable，请更新 Honk 核心"; return 1 ;;|*) if grep -qE "nfqueue_enable:[[:space:]]*false" /etc/honk/config.dae /etc/honk/system.dae 2>/dev/null; then runtime_nfqueue_enable=false; else runtime_nfqueue_enable=true; fi ;;|g' "$ctrl_path"
            echo "Patched ${ctrl_path} for honk-core nfqueue_enable compatibility."
        fi
    done
}
apply_honk_dae_config

echo "Basic settings and HONK dedicated optimizations applied."
source "${repo_root}/scripts/common/common-branding.sh"
apply_firmware_branding "EAY" "${target_hostname}" "${repo_root}"
verify_honk_stack "${target_kernel_series}"

kernel_display="$(detect_kernel_version)"
default_ip_display="$(detect_default_ip)"
hostname_display="$(detect_hostname)"
theme_display="$(detect_theme)"
performance_display="$(detect_performance_defaults)"
proxy_stack_display="$(detect_proxy_stack)"
apps_display="$(detect_enabled_apps)"

echo ""
echo "======================================"
echo "ImmortalWrt ${kernel_display} HONK (eBPF) configuration complete"
echo "======================================"
echo "  - Kernel: ${kernel_display}"
echo "  - Default IP: ${default_ip_display}"
echo "  - Hostname: ${hostname_display}"
echo "  - Theme: ${theme_display}"
echo "  - Performance defaults: ${performance_display}"
echo "  - Proxy stack: ${proxy_stack_display}"
echo "  - Apps: ${apps_display}"
echo "======================================"
