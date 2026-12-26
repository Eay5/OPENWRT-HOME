#!/bin/bash
# LEDE 7.3 (HomeProxy / Physical) 独立 Part 1 脚本 (严格遵循 coolsnowwolf/lede 规范)
set -euo pipefail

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

echo "=== [LEDE 7.3 Part 1] 更新 LEDE 官方 Feeds ==="
sed -i '\|^src-git helloworld |d' feeds.conf.default 2>/dev/null || true
cat feeds.conf.default
./scripts/feeds update -a

echo "=== [LEDE 7.3 Part 1] 同步 Argon 主题最新上游 ==="
rm -rf feeds/luci/themes/luci-theme-argon package/feeds/luci/luci-theme-argon package/lean/luci-theme-argon package/luci-theme-argon 2>/dev/null || true
rm -rf package/luci-app-argon-config feeds/luci/applications/luci-app-argon-config package/feeds/luci/luci-app-argon-config 2>/dev/null || true
safe_git_clone "https://github.com/jerrykuku/luci-theme-argon.git" "package/luci-theme-argon"
if [ -f "package/luci-theme-argon/Makefile" ]; then
    argon_ver="$(sed -n 's/^PKG_VERSION:=[[:space:]]*//p' package/luci-theme-argon/Makefile 2>/dev/null | tr -d '\r' | head -n 1)"
    argon_ver="${argon_ver:-3.1.1}"
    argon_ver="${argon_ver#v}"
    sed -i 's|include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|g' package/luci-theme-argon/Makefile 2>/dev/null || true
    sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${argon_ver}/g" package/luci-theme-argon/Makefile
    sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' package/luci-theme-argon/Makefile 2>/dev/null || true
    sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' package/luci-theme-argon/Makefile 2>/dev/null || true
    echo "Argon theme synced: v${argon_ver}"
fi

echo "=== [LEDE 7.3 Part 1] 拉取并定制 HomeProxy (ImmortalWrt 上游) ==="
rm -rf feeds/luci/applications/luci-app-homeproxy package/feeds/luci/luci-app-homeproxy package/homeproxy 2>/dev/null || true
safe_git_clone "https://github.com/immortalwrt/homeproxy.git" "package/homeproxy"
if [ -f package/homeproxy/Makefile ]; then
    sed -i 's|include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|g' package/homeproxy/Makefile 2>/dev/null || true
    if ! grep -q 'ucode-mod-math' package/homeproxy/Makefile; then
        sed -i 's/+ucode-mod-digest.*$/+ucode-mod-digest \\\n\t+ucode-mod-math/' package/homeproxy/Makefile 2>/dev/null || true
    fi
    sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' package/homeproxy/Makefile 2>/dev/null || true
    sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' package/homeproxy/Makefile 2>/dev/null || true
fi

python3 - << 'PYEOF'
import os, re

hp_dir = "package/homeproxy"
gen_client = os.path.join(hp_dir, "root/etc/homeproxy/scripts/generate_client.uc")
if os.path.isfile(gen_client):
    with open(gen_client, "r", encoding="utf-8") as f:
        content = f.read()
    content = re.sub(r"^\s*sniff_override_destination.*?\n", "", content, flags=re.MULTILINE)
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

    # 修复 sing-box 1.14+ 将 dns.rules 中的 strategy 和 geoip-cn 地址过滤字段升级为 FATAL 导致崩溃循环的问题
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

    # 在 bypass_mainland_china 等非 custom 模式下默认注入 QUIC 阻断规则，防止 Google/Antigravity 验证打转
    sniff_anchor = "\t\t{\n\t\t\taction: 'sniff'\n\t\t}\n\t],"
    quic_inject = "\t\t{\n\t\t\taction: 'sniff'\n\t\t},\n\t\t{\n\t\t\tprotocol: 'quic',\n\t\t\taction: 'reject'\n\t\t}\n\t],"
    if "protocol: 'quic'" not in content and sniff_anchor in content:
        content = content.replace(sniff_anchor, quic_inject, 1)

    # 替换国内易超时的 fastly.jsdelivr.net 为 gcore.jsdelivr.net，避免重启后 sing-box 初始化规则集超时崩溃并锁死本机 DNS
    content = content.replace("https://fastly.jsdelivr.net/gh/", "https://gcore.jsdelivr.net/gh/")

    with open(gen_client, "w", encoding="utf-8") as f:
        f.write(content)
    print("Patched HomeProxy generate_client.uc (DoH Anycast + sing-box 1.14+ DNS compat + QUIC reject).")

init_hp = os.path.join(hp_dir, "root/etc/init.d/homeproxy")
if os.path.isfile(init_hp):
    with open(init_hp, "r", encoding="utf-8") as f:
        icontent = f.read()
    if "GOMEMLIMIT=" not in icontent:
        icontent = re.sub(
            r"(procd_set_param command \"\$PROG\" run --config \"\$RUN_DIR/sing-box-c\.json\")",
            r'\1\n\tprocd_set_param env GOMEMLIMIT=512MiB GOGC=50',
            icontent,
            count=1,
        )
        with open(init_hp, "w", encoding="utf-8") as f:
            f.write(icontent)

def_config = os.path.join(hp_dir, "root/etc/config/homeproxy")
if os.path.isfile(def_config):
    with open(def_config, "r", encoding="utf-8") as f:
        content = f.read()
    content = re.sub(r"option ipv6_support '1'", "option ipv6_support '0'", content)
    content = re.sub(r"option dns_server '8.8.8.8'", "option dns_server 'https://8.8.8.8/dns-query'", content)
    with open(def_config, "w", encoding="utf-8") as f:
        f.write(content)
print("Patched HomeProxy for LEDE 7.3.")
PYEOF

echo "=== [LEDE 7.3 Part 1] 同步 SmartDNS (PikuZheng 增强上游) ==="
rm -rf feeds/luci/applications/luci-app-smartdns package/feeds/luci/luci-app-smartdns 2>/dev/null || true
rm -rf feeds/packages/net/smartdns package/feeds/packages/smartdns package/smartdns package/luci-app-smartdns 2>/dev/null || true
safe_git_clone "https://github.com/pymumu/openwrt-smartdns.git" "package/smartdns"
safe_git_clone "https://github.com/pymumu/luci-app-smartdns.git" "package/luci-app-smartdns"
sed -i 's#https://www.github.com/pymumu/smartdns.git#https://github.com/PikuZheng/smartdns.git#g' package/smartdns/Makefile 2>/dev/null || true
sed -i 's#https://github.com/pymumu/smartdns.git#https://github.com/PikuZheng/smartdns.git#g' package/smartdns/Makefile 2>/dev/null || true

smartdns_tag="$(git ls-remote --tags --refs https://github.com/PikuZheng/smartdns.git 2>/dev/null | grep -v 'canary' | grep -oE 'refs/tags/1\.[0-9]+\.v[0-9.]+' | sed 's#refs/tags/##' | sort -V | tail -n 1 || true)"
smartdns_ver="${smartdns_tag:-1.2026.v48.4.2}"
smartdns_ver="${smartdns_ver//.v/.}"
smartdns_ver="${smartdns_ver#v}"
smartdns_commit=""
if [ -n "${smartdns_tag}" ]; then
    smartdns_commit="$(git ls-remote --tags https://github.com/PikuZheng/smartdns.git "refs/tags/${smartdns_tag}" 2>/dev/null | cut -f1 | head -n 1 || true)"
fi
[ -z "${smartdns_commit}" ] && smartdns_commit="$(git ls-remote https://github.com/PikuZheng/smartdns.git refs/heads/master 2>/dev/null | cut -f1 || true)"
smartdns_commit="${smartdns_commit:-395ea7e05619ed030c4898467d56e59445ffb84e}"
sed -i "s/^PKG_SOURCE_VERSION:=.*/PKG_SOURCE_VERSION:=${smartdns_commit}/g" package/smartdns/Makefile
sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${smartdns_ver}/g" package/smartdns/Makefile
sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${smartdns_ver}/g" package/luci-app-smartdns/Makefile 2>/dev/null || true
sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' package/smartdns/Makefile package/luci-app-smartdns/Makefile 2>/dev/null || true
sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' package/smartdns/Makefile package/luci-app-smartdns/Makefile 2>/dev/null || true
sed -i 's|^[[:space:]]*include .*rust-package\.mk.*|-include $(TOPDIR)/feeds/packages/lang/rust/rust-package.mk|g' package/smartdns/Makefile 2>/dev/null || true
sed -i 's|PACKAGE_smartdns-ui:rust/host||g' package/smartdns/Makefile 2>/dev/null || true
echo "SmartDNS pinned: ${smartdns_ver} (${smartdns_commit:0:8})"

echo "=== [LEDE 7.3 Part 1] 更新 Golang 与 Sing-box 至最新稳定版 ==="
golang_branch="$(git ls-remote --heads https://github.com/sbwml/packages_lang_golang.git 2>/dev/null | grep -o 'refs/heads/[0-9]\+\.x' | sed 's#refs/heads/##' | sort -V | tail -n 1 || true)"
golang_branch="${golang_branch:-27.x}"
rm -rf feeds/packages/lang/golang package/feeds/packages/golang 2>/dev/null || true
safe_git_clone "https://github.com/sbwml/packages_lang_golang" "feeds/packages/lang/golang" "${golang_branch}"
if [ -f feeds/packages/lang/golang/golang-build.sh ]; then
    sed -i '1a export GOEXPERIMENT=none\nexport GOAMD64=v3' feeds/packages/lang/golang/golang-build.sh 2>/dev/null || true
fi
for mk in feeds/packages/lang/golang/golang-package.mk feeds/packages/lang/golang/golang-values.mk; do
    if [ -f "$mk" ]; then
        sed -i 's/GOENV=off/GOENV=off GOEXPERIMENT=none GOAMD64=v3/g' "$mk" 2>/dev/null || true
        sed -i 's/GOAMD64:=v1/GOAMD64:=v3/g' "$mk" 2>/dev/null || true
    fi
done

singbox_tag="$(git ls-remote --tags --refs https://github.com/SagerNet/sing-box.git 2>/dev/null | grep -oE 'refs/tags/v[0-9]+\.[0-9]+(\.[0-9]+)?$' | sed 's#refs/tags/v##' | sort -V | tail -n 1 || true)"
singbox_tag="${singbox_tag:-1.13.19}"
for singbox_mk in feeds/packages/net/sing-box/Makefile package/feeds/packages/sing-box/Makefile; do
    if [ -f "$singbox_mk" ]; then
        sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${singbox_tag}/g" "$singbox_mk"
        sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" "$singbox_mk" 2>/dev/null || true
        sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$singbox_mk"
        sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$singbox_mk" 2>/dev/null || true
        sed -i '/GO_PKG_BUILD_VARS/ s/$/ GOEXPERIMENT=none GOAMD64=v3/' "$singbox_mk" 2>/dev/null || true
    fi
done
echo "Sing-box pinned: v${singbox_tag} (GOAMD64=v3)"

echo "=== [LEDE 7.3 Part 1] 同步 ImmortalWrt packages (master) 最新 AdGuardHome ==="
agh_tmp="/tmp/immortalwrt-agh-$$"
rm -rf "$agh_tmp" 2>/dev/null || true
if git clone --depth 1 -b master --filter=blob:none --sparse "https://github.com/immortalwrt/packages.git" "$agh_tmp" 2>/dev/null \
    && git -C "$agh_tmp" sparse-checkout set net/adguardhome 2>/dev/null \
    && [ -f "$agh_tmp/net/adguardhome/Makefile" ]; then
    rm -rf feeds/packages/net/adguardhome package/feeds/packages/adguardhome package/adguardhome 2>/dev/null || true
    cp -a "$agh_tmp/net/adguardhome" package/adguardhome
    sed -i 's|include \.\./\.\./lang/golang/golang-package\.mk|include $(TOPDIR)/feeds/packages/lang/golang/golang-package.mk|g' package/adguardhome/Makefile 2>/dev/null || true
    agh_ver="$(grep -m1 '^PKG_VERSION:=' package/adguardhome/Makefile | cut -d= -f2 || true)"
    echo "AdGuardHome synced from immortalwrt/packages (master) -> package/adguardhome: ${agh_ver:-unknown}"
else
    echo "WARNING: Failed to sync AdGuardHome from immortalwrt/packages (master), keeping LEDE feed version."
fi
rm -rf "$agh_tmp" 2>/dev/null || true

echo "=== [LEDE 7.3 Part 1] 完成 ==="
