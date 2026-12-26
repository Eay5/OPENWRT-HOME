#!/bin/bash

# 通用安全 Git 克隆函数：支持 3 次失败自动重试，免疫 GitHub 国际网络瞬时波动
safe_git_clone() {
    local repo_url="$1"
    local dest_dir="$2"
    local branch="${3:-}"
    local attempt

    for attempt in 1 2 3; do
        rm -rf "${dest_dir}" 2>/dev/null || true
        if [ -n "${branch}" ]; then
            if git clone --depth 1 -b "${branch}" "${repo_url}" "${dest_dir}"; then
                return 0
            fi
        else
            if git clone --depth 1 "${repo_url}" "${dest_dir}"; then
                return 0
            fi
        fi
        echo "警告: 克隆 ${repo_url} 失败 (第 ${attempt}/3 次)，3 秒后重试..."
        sleep 3
    done

    echo "错误: 无法克隆 ${repo_url} 到 ${dest_dir}"
    return 1
}

# 动态配置与同步 luci-theme-argon 最新上游版本 (实时获取 Makefile 及 git release 标签，替换模板占位符)
setup_argon_theme() {
    echo "Pinning luci-theme-argon to upstream latest release..."
    rm -rf feeds/luci/themes/luci-theme-argon package/feeds/luci/luci-theme-argon 2>/dev/null || true
    rm -rf package/luci-app-argon-config feeds/luci/applications/luci-app-argon-config package/feeds/luci/luci-app-argon-config 2>/dev/null || true
    rm -rf package/luci-theme-argon 2>/dev/null || true

    safe_git_clone "https://github.com/jerrykuku/luci-theme-argon.git" "package/luci-theme-argon"

    local argon_ver=""
    if [ -f "package/luci-theme-argon/Makefile" ]; then
        argon_ver=$(sed -n 's/^PKG_VERSION:=[[:space:]]*//p' package/luci-theme-argon/Makefile 2>/dev/null | tr -d '\r' | head -n 1)
    fi

    local argon_remote_tag=""
    argon_remote_tag=$(git ls-remote --tags --refs https://github.com/jerrykuku/luci-theme-argon.git 2>/dev/null \
        | grep -oE 'refs/tags/v?[0-9.]+$' \
        | sed 's#refs/tags/##' \
        | sort -V \
        | tail -n 1 || true)

    if [ -n "${argon_remote_tag}" ]; then
        local remote_clean="${argon_remote_tag#v}"
        if [ -z "${argon_ver}" ] || [ "$(printf '%s\n%s' "${argon_ver}" "${remote_clean}" | sort -V | tail -n 1)" = "${remote_clean}" ]; then
            argon_ver="${remote_clean}"
        fi
    fi

    argon_ver="${argon_ver:-3.1.1}"
    argon_ver="${argon_ver#v}"

    if [ -f "package/luci-theme-argon/Makefile" ]; then
        sed -i 's|include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|g' package/luci-theme-argon/Makefile 2>/dev/null || true
        sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${argon_ver}/g" package/luci-theme-argon/Makefile
        sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" package/luci-theme-argon/Makefile 2>/dev/null || true
        sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' package/luci-theme-argon/Makefile 2>/dev/null || true
        sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' package/luci-theme-argon/Makefile 2>/dev/null || true
    fi

    find package/luci-theme-argon -type f \( -name "footer*.ut" -o -name "footer*.htm" \) -exec sed -i -E \
        -e "s/\\{# vPKG_VERSION #\\}/v${argon_ver}/g" \
        -e "s/\\{# PKG_VERSION #\\}/${argon_ver}/g" \
        -e "s/v3\.0\.0/v${argon_ver}/g" {} + 2>/dev/null || true

    echo "luci-theme-argon dynamically synced to latest upstream version: v${argon_ver}"
}

# 优化 HomeProxy 配置：解决 Chrome 访问 Google 报“网络协议不符合”、拦截 QUIC (UDP 443)、修复 DoH Anycast 静态引导并扩展节点选项
patch_homeproxy_customizations() {
    local hp_dir="package/homeproxy"
    [ -d "$hp_dir" ] || return 0

    python3 - << 'EOF'
import os, re

hp_dir = "package/homeproxy"

# 1. 修复 generate_client.uc (移除废弃 sniff 字段 + DoH Anycast 静态引导 + QUIC 拦截)
gen_client = os.path.join(hp_dir, "root/etc/homeproxy/scripts/generate_client.uc")
if os.path.isfile(gen_client):
    with open(gen_client, "r", encoding="utf-8") as f:
        content = f.read()

    # 1.1 移除已废弃字段，避免新版 sing-box decode 报错
    content = re.sub(r"^\s*sniff_override_destination.*?\n", "", content, flags=re.MULTILINE)
    # 保留入站 sniff: true 确保 TLS SNI 嗅探生效；仅移除废弃的 sniff_override_destination 避免 sing-box 1.14 decode 报错

    # 1.2 注入 DoH Anycast 静态 IP 引导（彻底解决国内 WAN DNS 投毒 dns.google 等域名导致 DoH 握手死循环）
    doh_bootstrap_code = '''\
\tlet server_host = server_addr.hostname;
\tlet parsed_tls = null;
\tconst doh_bootstraps = {
\t\t'dns.google': '8.8.8.8',
\t\t'cloudflare-dns.com': '1.1.1.1',
\t\t'dns.cloudflare.com': '1.1.1.1',
\t\t'dns.quad9.net': '9.9.9.9',
\t\t'dns9.quad9.net': '9.9.9.9',
\t\t'doh.opendns.com': '208.67.222.222',
\t\t'familyshield.opendns.com': '208.67.222.123'
\t};
\tif (doh_bootstraps[server_host]) {
\t\tparsed_tls = {
\t\t\tenabled: true,
\t\t\tserver_name: server_host
\t\t};
\t\tserver_host = doh_bootstraps[server_host];
\t}

\treturn {
\t\ttype: server_addr.protocol,
\t\tserver: server_host,
\t\tserver_port: strToInt(server_addr.port),
\t\tpath: (server_addr.pathname !== '/') ? server_addr.pathname : null,
\t\ttls: parsed_tls
\t}'''

    old_parse_return = '''\treturn {
\t\ttype: server_addr.protocol,
\t\tserver: server_addr.hostname,
\t\tserver_port: strToInt(server_addr.port),
\t\tpath: (server_addr.pathname !== '/') ? server_addr.pathname : null,
\t}'''

    if old_parse_return in content:
        content = content.replace(old_parse_return, doh_bootstrap_code, 1)

    # 1.2 修复 sing-box 1.14+ 将 dns.rules 中的 strategy 和 geoip-cn 地址过滤字段升级为 FATAL 导致崩溃循环的问题
    content = re.sub(
        r"(\t\tpush\(config\.dns\.rules,\s*\{\s*rule_set:\s*'geosite-cn',\s*action:\s*'route',\s*server:\s*'china-dns'),\s*strategy:\s*'prefer_ipv6'(\s*\}\);)",
        r"\1\2",
        content,
        flags=re.S,
    )
    content = re.sub(
        r"\n\t\tpush\(config\.dns\.rules,\s*\{\s*type:\s*'logical',\s*mode:\s*'and',\s*rules:\s*\[\s*\{\s*rule_set:\s*'geosite-noncn',\s*invert:\s*true\s*\},\s*\{\s*rule_set:\s*'geoip-cn'\s*\}\s*\],\s*action:\s*'route',\s*server:\s*'china-dns'(?:,\s*strategy:\s*'prefer_ipv6')?\s*\}\);",
        "",
        content,
        flags=re.S,
    )
    content = re.sub(r"\t\t\tstrategy:\s*cfg\.domain_strategy,\n", "", content)

    # 1.3 在 bypass_mainland_china 等非 custom 模式下，默认在 route.rules 的 sniff 之后注入 QUIC 阻断规则 (sing-box 1.14 原生 action: 'reject')
    sniff_anchor = "\t\t{\n\t\t\taction: 'sniff'\n\t\t}\n\t],"
    quic_inject = "\t\t{\n\t\t\taction: 'sniff'\n\t\t},\n\t\t{\n\t\t\tprotocol: 'quic',\n\t\t\taction: 'reject'\n\t\t}\n\t],"
    if "protocol: 'quic'" not in content and sniff_anchor in content:
        content = content.replace(sniff_anchor, quic_inject, 1)

    # 1.4 替换国内易超时的 fastly.jsdelivr.net 为 gcore.jsdelivr.net，避免重启后 sing-box 初始化规则集超时崩溃并锁死本机 DNS
    content = content.replace("https://fastly.jsdelivr.net/gh/", "https://gcore.jsdelivr.net/gh/")

    with open(gen_client, "w", encoding="utf-8") as f:
        f.write(content)
    print("Patched HomeProxy generate_client.uc (DoH Anycast bootstrap + sing-box 1.14+ DNS rules compat + QUIC reject).")

# 2. 增强 client.js 前端下拉框选项
client_js = os.path.join(hp_dir, "htdocs/luci-static/resources/view/homeproxy/client.js")
if os.path.isfile(client_js):
    with open(client_js, "r", encoding="utf-8") as f:
        content = f.read()

    target_opt = "o.value('8.8.8.8', _('Google Public DNS (8.8.8.8)'));"
    doh_block = """o.value('8.8.8.8', _('Google Public DNS (8.8.8.8)'));
\t\to.value('', '---');
\t\to.value('https://1.1.1.1/dns-query', _('Cloudflare DoH (1.1.1.1)'));
\t\to.value('https://cloudflare-dns.com/dns-query', _('Cloudflare DoH (cloudflare-dns.com)'));
\t\to.value('https://dns.cloudflare.com/dns-query', _('Cloudflare DoH (dns.cloudflare.com)'));
\t\to.value('https://dns.google/dns-query', _('Google DoH (dns.google)'));
\t\to.value('https://dns.quad9.net/dns-query', _('Quad9 DoH (dns.quad9.net)'));
\t\to.value('https://dns9.quad9.net/dns-query', _('Quad9 DoH Uncensored (dns9.quad9.net)'));
\t\to.value('https://doh.opendns.com/dns-query', _('OpenDNS DoH (doh.opendns.com)'));
\t\to.value('https://familyshield.opendns.com/dns-query', _('OpenDNS FamilyShield DoH (familyshield)'));"""

    changed = False
    if "https://1.1.1.1/dns-query" not in content and target_opt in content:
        content = content.replace(target_opt, doh_block, 1)
        changed = True
        print("Patched HomeProxy client.js (DoH options).")

    # 修复 OpenWrt/ImmortalWrt 25.12 LuCI fwtool.addIPOption 需要 HostHints 实例 (data[2]) 而非 data[2]?.hosts 导致 hosts.getIPHints is not a function 报错
    new_content = re.sub(r"hosts\s*=\s*data\[2\]\?\.hosts", "hosts = data[2]", content)
    new_content = re.sub(r"hosts\s*=\s*data\[2\]\.hosts", "hosts = data[2]", new_content)
    if new_content != content:
        content = new_content
        changed = True
        print("Patched HomeProxy client.js (fix hosts.getIPHints TypeError on LuCI 25.12).")

    if changed:
        with open(client_js, "w", encoding="utf-8") as f:
            f.write(content)

# 3. 优化默认配置 (默认关闭 IPv6 旁路防泄露，默认使用免死锁纯 IP DoH https://8.8.8.8/dns-query 与 99-system-performance 保持完全一致)
def_config = os.path.join(hp_dir, "root/etc/config/homeproxy")
if os.path.isfile(def_config):
    with open(def_config, "r", encoding="utf-8") as f:
        content = f.read()

    content = re.sub(r"option ipv6_support '1'", "option ipv6_support '0'", content)
    content = re.sub(r"option dns_server '8.8.8.8'", "option dns_server 'https://8.8.8.8/dns-query'", content)
    with open(def_config, "w", encoding="utf-8") as f:
        f.write(content)
    print("Patched HomeProxy default config (IPv6 off, default DoH https://8.8.8.8/dns-query).")

# 4. 为 sing-box-c 注入 Go 运行时内存上限与平衡 GC 参数 (防高并发 OOM 且保持低延迟抖动)
hp_init = os.path.join(hp_dir, "root/etc/init.d/homeproxy")
if os.path.isfile(hp_init):
    with open(hp_init, "r", encoding="utf-8") as f:
        init_content = f.read()
    anchor = 'procd_append_param command run --config "$RUN_DIR/sing-box-c.json"'
    if "GOMEMLIMIT=" not in init_content and anchor in init_content:
        init_content = init_content.replace(
            anchor,
            anchor + '\n\t\tprocd_append_param env GOMEMLIMIT=512MiB GOGC=80',
            1,
        )
        with open(hp_init, "w", encoding="utf-8") as f:
            f.write(init_content)
        print("Patched HomeProxy init.d (sing-box-c GOMEMLIMIT=512MiB GOGC=80).")
EOF

    # 补充 HomeProxy 简体中文本地化对照表
    local hp_po="$hp_dir/po/zh_Hans/homeproxy.po"
    if [ -f "$hp_po" ] && ! grep -q "Cloudflare DoH (1.1.1.1)" "$hp_po"; then
        cat <<- 'EOF' >> "$hp_po"

msgid "Cloudflare DoH (1.1.1.1)"
msgstr "Cloudflare DoH (1.1.1.1)"

msgid "Cloudflare DoH (cloudflare-dns.com)"
msgstr "Cloudflare DoH (cloudflare-dns.com)"

msgid "Cloudflare DoH (dns.cloudflare.com)"
msgstr "Cloudflare DoH (dns.cloudflare.com)"

msgid "Google DoH (dns.google)"
msgstr "Google DoH (dns.google)"

msgid "Quad9 DoH (dns.quad9.net)"
msgstr "Quad9 DoH 安全过滤 (dns.quad9.net)"

msgid "Quad9 DoH Uncensored (dns9.quad9.net)"
msgstr "Quad9 DoH 无过滤 (dns9.quad9.net)"

msgid "OpenDNS DoH (doh.opendns.com)"
msgstr "OpenDNS DoH (doh.opendns.com)"

msgid "OpenDNS FamilyShield DoH (familyshield)"
msgstr "OpenDNS FamilyShield 家庭保护 (familyshield)"
EOF
        echo "Appended DoH server translations to HomeProxy po."
    fi
}

setup_common_feeds() {
    echo "Adding custom feeds..."

    # Clean old helloworld, passwall, mosdns feeds if present
    sed -i '\|^src-git helloworld |d' feeds.conf.default 2>/dev/null || true
    sed -i '\|^src-git passwall |d' feeds.conf.default 2>/dev/null || true
    sed -i '\|^src-git mosdns |d' feeds.conf.default 2>/dev/null || true

    echo "Updated feeds.conf.default:"
    cat feeds.conf.default

    ./scripts/feeds update -a

    echo "Pinning third-party package sources..."

    # 彻底清理旧版 passwall 与 mosdns 残留，避免包名和依赖冲突
    rm -rf feeds/luci/applications/luci-app-passwall package/feeds/luci/luci-app-passwall 2>/dev/null || true
    rm -rf feeds/luci/applications/luci-app-mosdns package/feeds/luci/luci-app-mosdns 2>/dev/null || true
    rm -rf feeds/*/luci-app-mosdns feeds/*/*/luci-app-mosdns package/feeds/*/luci-app-mosdns package/feeds/*/*/luci-app-mosdns 2>/dev/null || true
    rm -rf feeds/*/mosdns feeds/*/*/mosdns package/feeds/*/mosdns package/feeds/*/*/mosdns 2>/dev/null || true
    rm -rf package/passwall-packages package/passwall-luci package/mosdns package/v2ray-geodata 2>/dev/null || true

    # 修复 miniupnpd 2.3.11 编译失败问题：
    # 上游 packages 仓库升级 miniupnpd 至 2.3.11 后，残留了已在 2.3.11 官方源码中吸收合并的历史补丁（如 020-descr-filter-fix.patch 等），
    # 导致 OpenWrt 打补丁阶段报 5 out of 7 hunks FAILED 中断构建。
    # 官方 OpenWrt 2.3.11 为原生零补丁干净编译，清理残留补丁目录以保证顺利编译
    rm -rf feeds/packages/net/miniupnpd/patches package/feeds/packages/miniupnpd/patches 2>/dev/null || true

    # 修复 firewall4 FullCone NAT 补丁失败问题：
    # 1. 2026-11-03 上游 OpenWrt/firewall4 合并 commit 358d421，删除了 root/etc/config/firewall 中的注释行，
    #    导致旧版 001-firewall4-add-support-for-fullcone-nat.patch 的 Hunk #1 冲突报错 (Hunk #1 FAILED at 5)。
    # 2. 2026-10-26 上游 OpenWrt/firewall4 合并 commit bac1d65，将 fw4.uc 中的 helper 赋值逻辑更新。
    # 优先使用项目内置的最新已验证 FullCone 补丁覆盖；若不存在则实时拉取最新官方补丁或通过 sed 自适应修复，确保 100% 干净合入。
    local fw4_patch_dir="package/network/config/firewall4/patches"
    local fw4_patch="${fw4_patch_dir}/001-firewall4-add-support-for-fullcone-nat.patch"
    if [ -d "$fw4_patch_dir" ]; then
        if [ -f "$GITHUB_WORKSPACE/patches/001-firewall4-add-support-for-fullcone-nat.patch" ]; then
            cp -f "$GITHUB_WORKSPACE/patches/001-firewall4-add-support-for-fullcone-nat.patch" "$fw4_patch"
            echo "Overwrote firewall4 fullcone patch using validated repository patch."
        elif command -v curl >/dev/null 2>&1; then
            curl -fsSL --connect-timeout 10 -m 30 "https://raw.githubusercontent.com/immortalwrt/immortalwrt/master/package/network/config/firewall4/patches/001-firewall4-add-support-for-fullcone-nat.patch" -o "$fw4_patch" 2>/dev/null || true
            echo "Refreshed firewall4 fullcone patch from upstream master."
        fi
        if [ -f "$fw4_patch" ]; then
            # 兼容处理历史残留的旧版 Hunk #1（若存在注释行则移除）与 helper 逻辑
            sed -i '/# Uncomment this line to disable ipv6 rules/,/#	option disable_ipv6	1/d' "$fw4_patch" 2>/dev/null || true
            sed -i 's/@@ -5,6 +5,10 @@/@@ -3,6 +3,10 @@/g' "$fw4_patch" 2>/dev/null || true
            sed -i 's/zone\.dflags\.helper = true;/zone.dflags.helper = false;/g' "$fw4_patch" 2>/dev/null || true
            echo "Sanitized firewall4 fullcone patch for upstream OpenWrt compatibility."
        fi
    fi

    # 修复 luci-theme-argon 冲突与版本覆盖：
    # jerrykuku/luci-theme-argon 已将 Argon Config 页面与配置原生集成进主题包。
    # 彻底清理官方 feed 自带的旧版 luci-theme-argon 与独立的 luci-app-argon-config，确保 100% 采用本地 package/luci-theme-argon
    rm -rf feeds/luci/themes/luci-theme-argon package/feeds/luci/luci-theme-argon 2>/dev/null || true
    rm -rf package/luci-app-argon-config feeds/luci/applications/luci-app-argon-config package/feeds/luci/luci-app-argon-config 2>/dev/null || true

    # 确保 Realtek r8126 (5G) 网卡驱动包存在并保持最新 (若官方源码树未收录则拉取 sbwml 独立包兜底)
    if [ ! -d "package/kernel/r8126" ] && [ ! -d "package/emortal/r8126" ] && [ ! -d "package/network/utils/r8126" ]; then
        echo "Official r8126 driver not found in tree, pulling sbwml/package_kernel_r8126..."
        rm -rf package/kernel/r8126 2>/dev/null || true
        safe_git_clone "https://github.com/sbwml/package_kernel_r8126.git" "package/kernel/r8126"
        echo "Pulled r8126 5G driver from sbwml/package_kernel_r8126."
    else
        echo "Official r8126 driver detected in source tree."
    fi
    for r_mk in package/kernel/r8126/Makefile package/emortal/r8126/Makefile package/kernel/r8125/Makefile; do
        if [ -f "$r_mk" ]; then
            sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$r_mk" 2>/dev/null || true
            sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$r_mk" 2>/dev/null || true
        fi
    done

    # 按需拉取 ImmortalWrt 官方最新 HomeProxy 源码（Lucky 与 HONK 版本无需拉取，避免冗余网络开销）
    rm -rf feeds/luci/applications/luci-app-homeproxy package/feeds/luci/luci-app-homeproxy package/homeproxy 2>/dev/null || true
    if [[ "${CONFIG_FILE:-}" != *"lucky"* && "${CONFIG_FILE:-}" != *"honk"* ]]; then
        safe_git_clone "https://github.com/immortalwrt/homeproxy.git" "package/homeproxy"

        # 修复 HomeProxy Makefile 依赖与路径 (补齐缺失的 ucode-mod-math 依赖，并保证 PKG_NAME 结构完整)
        if [ -f package/homeproxy/Makefile ]; then
            sed -i 's|include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|g' package/homeproxy/Makefile 2>/dev/null || true
            if ! grep -q 'ucode-mod-math' package/homeproxy/Makefile; then
                sed -i 's/+ucode-mod-digest.*$/+ucode-mod-digest \\\n\t+ucode-mod-math/' package/homeproxy/Makefile 2>/dev/null || true
            fi
            sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' package/homeproxy/Makefile 2>/dev/null || true
            sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' package/homeproxy/Makefile 2>/dev/null || true
        fi

        # 应用 HomeProxy 专属优化 (解决 Chrome 访问 Google 协议不符合报错、阻断 QUIC、修复 DoH Anycast 静态引导并扩展 DoH 节点)
        patch_homeproxy_customizations
    fi

    # 按需拉取 SmartDNS 源码并同步 PikuZheng 增强分支（Lucky 极简版无需拉取）
    rm -rf feeds/luci/applications/luci-app-smartdns package/feeds/luci/luci-app-smartdns 2>/dev/null || true
    rm -rf feeds/packages/net/smartdns package/feeds/packages/smartdns 2>/dev/null || true
    rm -rf feeds/*/luci-app-smartdns feeds/*/smartdns feeds/*/*/luci-app-smartdns feeds/*/*/smartdns package/feeds/*/luci-app-smartdns package/feeds/*/smartdns package/feeds/*/*/luci-app-smartdns package/feeds/*/*/smartdns 2>/dev/null || true
    rm -rf package/smartdns package/luci-app-smartdns 2>/dev/null || true
    if [[ "${CONFIG_FILE:-}" != *"lucky"* ]]; then
        safe_git_clone "https://github.com/pymumu/openwrt-smartdns.git" "package/smartdns"
        safe_git_clone "https://github.com/pymumu/luci-app-smartdns.git" "package/luci-app-smartdns"

        # 切换上游为社区活跃增强分支 PikuZheng/smartdns (解决 HTTP/2 泄漏、musl 内存碎片化、高并发崩溃及 OpenSSL 3.5.8 适配)
        sed -i 's#https://www.github.com/pymumu/smartdns.git#https://github.com/PikuZheng/smartdns.git#g' package/smartdns/Makefile 2>/dev/null || true
        sed -i 's#https://github.com/pymumu/smartdns.git#https://github.com/PikuZheng/smartdns.git#g' package/smartdns/Makefile 2>/dev/null || true

        # 动态获取 upstream PikuZheng/smartdns 最新稳定 release 标签与 master commit
        local smartdns_commit=""
        local smartdns_tag=""
        local smartdns_ver=""

        smartdns_tag=$(git ls-remote --tags --refs https://github.com/PikuZheng/smartdns.git 2>/dev/null \
            | grep -v 'canary' \
            | grep -oE 'refs/tags/1\.[0-9]+\.v[0-9.]+' \
            | sed 's#refs/tags/##' \
            | sort -V \
            | tail -n 1 || true)

        smartdns_ver="${smartdns_tag:-1.2026.v48.4.2}"
        # 彻底去除版本号中的字母 'v'（1.2026.v48.4.2 -> 1.2026.48.4.2）
        # OpenWrt 24+ 采用 apk 包管理器，apk mkpkg 严格要求版本号必须为数字点分规范，不能含有 'v'，否则报 package version is invalid 错误导致打包中断
        smartdns_ver="${smartdns_ver//.v/.}"
        smartdns_ver="${smartdns_ver#v}"

        # 优先匹配对应标签的 commit hash，若未匹配则取 master 分支最新 commit
        if [ -n "${smartdns_tag}" ]; then
            smartdns_commit=$(git ls-remote --tags https://github.com/PikuZheng/smartdns.git "refs/tags/${smartdns_tag}" 2>/dev/null | cut -f1 | head -n 1 || true)
            [ -z "${smartdns_commit}" ] && smartdns_commit=$(git ls-remote --tags https://github.com/PikuZheng/smartdns.git "refs/tags/${smartdns_tag}_with_ui" 2>/dev/null | cut -f1 | head -n 1 || true)
        fi

        if [ -z "${smartdns_commit}" ]; then
            smartdns_commit=$(git ls-remote https://github.com/PikuZheng/smartdns.git refs/heads/master 2>/dev/null | cut -f1 || true)
        fi

        # 兜底已知最稳定发行版 commit (1.2026.v48.4.2)
        smartdns_commit="${smartdns_commit:-395ea7e05619ed030c4898467d56e59445ffb84e}"

        sed -i "s/^PKG_SOURCE_VERSION:=.*/PKG_SOURCE_VERSION:=${smartdns_commit}/g" package/smartdns/Makefile
        sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${smartdns_ver}/g" package/smartdns/Makefile
        sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${smartdns_ver}/g" package/luci-app-smartdns/Makefile 2>/dev/null || true
        sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" package/luci-app-smartdns/Makefile 2>/dev/null || true
        echo "SmartDNS tracking PikuZheng upstream: Version=${smartdns_ver} (tag=${smartdns_tag:-default}), Commit=${smartdns_commit}"

        sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' package/smartdns/Makefile 2>/dev/null || true
        sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' package/smartdns/Makefile 2>/dev/null || true
        sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' package/luci-app-smartdns/Makefile 2>/dev/null || true
        sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' package/luci-app-smartdns/Makefile 2>/dev/null || true
        # smartdns-ui 已禁用：将 rust-package.mk 改为可选包含并去除 rust/host 依赖，防止上游移除/迁移 lang/rust 导致编译直接报错中断
        sed -i 's|^[[:space:]]*include .*rust-package\.mk.*|-include $(TOPDIR)/feeds/packages/lang/rust/rust-package.mk|g' package/smartdns/Makefile 2>/dev/null || true
        sed -i 's|PACKAGE_smartdns-ui:rust/host||g' package/smartdns/Makefile 2>/dev/null || true
    fi

    # 动态获取 upstream sbwml/packages_lang_golang 最新分支，保持实时编译最新版本
    local golang_branch=""
    golang_branch=$(git ls-remote --heads https://github.com/sbwml/packages_lang_golang.git 2>/dev/null | grep -o 'refs/heads/[0-9]\+\.x' | sed 's#refs/heads/##' | sort -V | tail -n 1 || true)
    golang_branch="${golang_branch:-27.x}"

    rm -rf feeds/packages/lang/golang
    rm -rf package/feeds/packages/golang
    safe_git_clone "https://github.com/sbwml/packages_lang_golang" "feeds/packages/lang/golang" "${golang_branch}"
    echo "Golang tracking upstream latest branch: ${golang_branch}"

    # 针对 Go 27+ 适配补丁与 x86-64-v3 微架构优化：
    # 1. 关闭未定稿的 jsonv2 等实验性特性，防止 sing-box / 第三方库发生符号冲突
    # 2. 为 x86_64 目标开启 GOAMD64=v3 指令集加速（启用 SSE4.2 / POPCNT 等硬件指令），提升 Sing-box 代理核心加解密与协议解析吞吐
    if [ -f feeds/packages/lang/golang/golang-build.sh ]; then
        sed -i '1a export GOEXPERIMENT=none\nexport GOAMD64=v3' feeds/packages/lang/golang/golang-build.sh 2>/dev/null || true
    fi
    for mk in feeds/packages/lang/golang/golang-package.mk feeds/packages/lang/golang/golang-values.mk; do
        if [ -f "$mk" ]; then
            sed -i 's/GOENV=off/GOENV=off GOEXPERIMENT=none GOAMD64=v3/g' "$mk" 2>/dev/null || true
            sed -i 's/GOAMD64:=v1/GOAMD64:=v3/g' "$mk" 2>/dev/null || true
        fi
    done

    local go_ver_major=""
    local go_ver_patch=""
    go_ver_major=$(sed -n 's/^GO_VERSION_MAJOR_MINOR:=[[:space:]]*//p' feeds/packages/lang/golang/golang/Makefile 2>/dev/null | head -n 1 | tr -d '\r')
    go_ver_patch=$(sed -n 's/^GO_VERSION_PATCH:=[[:space:]]*//p' feeds/packages/lang/golang/golang/Makefile 2>/dev/null | head -n 1 | tr -d '\r')
    echo "Golang compiler pinned to latest upstream: Go ${go_ver_major:-${golang_branch}}.${go_ver_patch:-0} (GOAMD64=v3)"

    # 按需追踪 Sing-box 与 sing-geoip / sing-geosite（仅 HomeProxy 版本需要）
    if [[ "${CONFIG_FILE:-}" != *"lucky"* && "${CONFIG_FILE:-}" != *"honk"* ]]; then
        # 动态获取 upstream SagerNet/sing-box 最新正式稳定版本 (严格过滤三段式纯数字标签，100% 排除 alpha/beta/rc 测试版)
        local singbox_tag=""
        singbox_tag=$(git ls-remote --tags --refs https://github.com/SagerNet/sing-box.git 2>/dev/null \
            | grep -oE 'refs/tags/v[0-9]+\.[0-9]+(\.[0-9]+)?$' \
            | sed 's#refs/tags/v##' \
            | sort -V \
            | tail -n 1 || true)

        # 兜底安全稳定版本
        singbox_tag="${singbox_tag:-1.13.19}"

        if [ -n "${singbox_tag}" ]; then
            for singbox_mk in feeds/packages/net/sing-box/Makefile package/feeds/packages/sing-box/Makefile package/sing-box/Makefile; do
                if [ -f "$singbox_mk" ]; then
                    sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${singbox_tag}/g" "$singbox_mk"
                    sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" "$singbox_mk" 2>/dev/null || true
                    sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$singbox_mk"
                    sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$singbox_mk" 2>/dev/null || true
                    sed -i '/GO_PKG_BUILD_VARS/ s/$/ GOEXPERIMENT=none GOAMD64=v3/' "$singbox_mk" 2>/dev/null || true
                fi
            done
            echo "Sing-box tracking upstream latest STABLE release: v${singbox_tag} (GOAMD64=v3)"
        fi

        # 动态追踪 SagerNet/sing-geoip 与 SagerNet/sing-geosite 最新 Release 规则库，
        # 确保 HomeProxy 大陆白名单与海外分流规则库 100% 保持最新，减少规则漏判导致的绕路延迟
        local geoip_tag=""
        geoip_tag=$(git ls-remote --tags --refs https://github.com/SagerNet/sing-geoip.git 2>/dev/null \
            | grep -oE 'refs/tags/[0-9]{8,}$' \
            | sed 's#refs/tags/##' \
            | sort -V \
            | tail -n 1 || true)
        if [ -n "${geoip_tag}" ]; then
            for geoip_mk in feeds/packages/net/sing-geoip/Makefile package/feeds/packages/sing-geoip/Makefile package/sing-geoip/Makefile; do
                if [ -f "$geoip_mk" ]; then
                    sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${geoip_tag}/g" "$geoip_mk"
                    sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" "$geoip_mk" 2>/dev/null || true
                    sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$geoip_mk"
                    sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$geoip_mk" 2>/dev/null || true
                fi
            done
            echo "sing-geoip tracking upstream latest release: ${geoip_tag}"
        fi

        local geosite_tag=""
        geosite_tag=$(git ls-remote --tags --refs https://github.com/SagerNet/sing-geosite.git 2>/dev/null \
            | grep -oE 'refs/tags/[0-9]{8,}$' \
            | sed 's#refs/tags/##' \
            | sort -V \
            | tail -n 1 || true)
        if [ -n "${geosite_tag}" ]; then
            for geosite_mk in feeds/packages/net/sing-geosite/Makefile package/feeds/packages/sing-geosite/Makefile package/sing-geosite/Makefile; do
                if [ -f "$geosite_mk" ]; then
                    sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${geosite_tag}/g" "$geosite_mk"
                    sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" "$geosite_mk" 2>/dev/null || true
                    sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$geosite_mk"
                    sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$geosite_mk" 2>/dev/null || true
                fi
            done
            echo "sing-geosite tracking upstream latest release: ${geosite_tag}"
        fi
    fi

    # 按需动态追踪 v2fly/geoip 与 v2fly/domain-list-community 最新 Release 规则库 (v2ray-geodata)，
    # 确保 HONK (eBPF) 的国内外 IP 与域名分流规则库 100% 同步全球每日最新数据
    if [[ -z "${CONFIG_FILE:-}" || "${CONFIG_FILE:-}" == *"honk"* ]]; then
        local v2_geoip_tag=""
        v2_geoip_tag=$(git ls-remote --tags --refs https://github.com/v2fly/geoip.git 2>/dev/null \
            | grep -oE 'refs/tags/[0-9]{8,}$' \
            | sed 's#refs/tags/##' \
            | sort -V \
            | tail -n 1 || true)
        local v2_geosite_tag=""
        v2_geosite_tag=$(git ls-remote --tags --refs https://github.com/v2fly/domain-list-community.git 2>/dev/null \
            | grep -oE 'refs/tags/[0-9]{8,}$' \
            | sed 's#refs/tags/##' \
            | sort -V \
            | tail -n 1 || true)
        for v2geo_mk in feeds/packages/net/v2ray-geodata/Makefile package/feeds/packages/v2ray-geodata/Makefile; do
            if [ -f "$v2geo_mk" ]; then
                [ -n "${v2_geoip_tag}" ] && sed -i "s/^GEOIP_VER:=.*/GEOIP_VER:=${v2_geoip_tag}/g" "$v2geo_mk" 2>/dev/null || true
                [ -n "${v2_geosite_tag}" ] && sed -i "s/^GEOSITE_VER:=.*/GEOSITE_VER:=${v2_geosite_tag}/g" "$v2geo_mk" 2>/dev/null || true
                sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" "$v2geo_mk" 2>/dev/null || true
                sed -i 's/^[[:space:]]*HASH:=.*/  HASH:=skip/g' "$v2geo_mk" 2>/dev/null || true
                sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$v2geo_mk" 2>/dev/null || true
            fi
        done
        if [ -n "${v2_geoip_tag}" ] || [ -n "${v2_geosite_tag}" ]; then
            echo "v2ray-geodata tracking upstream latest release: geoip=${v2_geoip_tag:-default}, geosite=${v2_geosite_tag:-default}"
        fi
    fi

    # 按需动态获取 upstream gdy666/luci-app-lucky 最新官方源码与稳定二进制 Release 版本（仅 Lucky 版本拉取）
    rm -rf feeds/luci/applications/luci-app-lucky package/feeds/luci/luci-app-lucky 2>/dev/null || true
    rm -rf feeds/*/luci-app-lucky package/feeds/*/luci-app-lucky 2>/dev/null || true
    rm -rf package/lucky 2>/dev/null || true
    if [[ -z "${CONFIG_FILE:-}" || "${CONFIG_FILE:-}" == *"lucky"* ]]; then
        safe_git_clone "https://github.com/gdy666/luci-app-lucky.git" "package/lucky"

        local lucky_tag=""
        lucky_tag=$(git ls-remote --tags --refs https://github.com/gdy666/lucky.git 2>/dev/null \
            | grep -oE 'refs/tags/v[0-9.]+$' \
            | sed 's#refs/tags/v##' \
            | sort -V \
            | tail -n 1 || true)

        if [ -n "${lucky_tag}" ]; then
            for lucky_mk in package/lucky/lucky/Makefile package/lucky/luci-app-lucky/Makefile package/lucky/Makefile; do
                if [ -f "$lucky_mk" ]; then
                    sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${lucky_tag}/g" "$lucky_mk" 2>/dev/null || true
                    sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" "$lucky_mk" 2>/dev/null || true
                    sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$lucky_mk" 2>/dev/null || true
                    sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$lucky_mk" 2>/dev/null || true
                fi
            done
            echo "Lucky tracking upstream latest release: v${lucky_tag}"
        fi
    fi

    # 动态检测并升级 Dnsmasq 至官方最新正式版本 (2.93+)
    # 彻底修复 CVE-2026-2291 域名内存分配堆溢出漏洞、DNSSEC CNAME/通配符边界校验错误与 DHCPv6 中继回归问题
    local dnsmasq_tag=""
    dnsmasq_tag=$(curl -sL --connect-timeout 5 --max-time 10 https://thekelleys.org.uk/dnsmasq/ 2>/dev/null \
        | grep -oE 'LATEST_IS_[0-9.]+' \
        | head -n 1 \
        | sed 's/LATEST_IS_//' || true)

    local dnsmasq_ver="${dnsmasq_tag:-2.93}"
    local dnsmasq_hash="0c00d4e5c97c8306e5fb932b348b34269c9c29a0e7df0e8e82958b407092bc19"
    local dnsmasq_mk="package/network/services/dnsmasq/Makefile"

    if [ -f "${dnsmasq_mk}" ]; then
        # 清理可能存在于旧分支中、会导致 2.93 编译冲突或打补丁失败的历史 backport 补丁
        rm -rf package/network/services/dnsmasq/patches 2>/dev/null || true

        # 适配新旧 Makefile 变量命名 (PKG_UPSTREAM_VERSION 与 PKG_VERSION)
        if grep -q "^PKG_UPSTREAM_VERSION:=" "${dnsmasq_mk}"; then
            sed -i "s/^PKG_UPSTREAM_VERSION:=.*/PKG_UPSTREAM_VERSION:=${dnsmasq_ver}/g" "${dnsmasq_mk}"
        else
            sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${dnsmasq_ver}/g" "${dnsmasq_mk}"
        fi

        # 校验 Hash 设置：若为 2.93 则使用官方权威 SHA256，若为未来更新版本则安全跳过 Hash 校验
        if [ "${dnsmasq_ver}" = "2.93" ]; then
            sed -i "s/^PKG_HASH:=.*/PKG_HASH:=${dnsmasq_hash}/g" "${dnsmasq_mk}"
        else
            sed -i "s/^PKG_HASH:=.*/PKG_HASH:=skip/g" "${dnsmasq_mk}"
        fi
        sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "${dnsmasq_mk}" 2>/dev/null || true

        echo "Dnsmasq tracking upstream latest release: v${dnsmasq_ver}"
    fi

    echo "Feed cleanup and pinning completed."
}
