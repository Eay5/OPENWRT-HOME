#!/bin/bash
# LEDE 7.3 HONK (eBPF) 独立 Part 1 脚本 (严格遵循 coolsnowwolf/lede 规范)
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

echo "=== [LEDE 7.3 HONK Part 1] 更新 LEDE 官方 Feeds ==="
sed -i '\|^src-git helloworld |d' feeds.conf.default 2>/dev/null || true
cat feeds.conf.default
./scripts/feeds update -a

echo "=== [LEDE 7.3 HONK Part 1] 同步 Argon 主题最新上游 ==="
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
fi

echo "=== [LEDE 7.3 HONK Part 1] 拉取 kenzok8/openwrt-honk (eBPF) ==="
rm -rf package/openwrt-honk package/honk feeds/luci/applications/luci-app-honk package/feeds/*/luci-app-honk 2>/dev/null || true
safe_git_clone "https://github.com/kenzok8/openwrt-honk.git" "package/openwrt-honk" "main"
find package/openwrt-honk -type f -name "Makefile" | while read -r mk; do
    sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$mk" 2>/dev/null || true
    sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$mk" 2>/dev/null || true
done

# 清理非 HONK 所需代理包
rm -rf package/homeproxy feeds/luci/applications/luci-app-homeproxy package/feeds/luci/luci-app-homeproxy 2>/dev/null || true
rm -rf feeds/packages/net/sing-box package/feeds/packages/sing-box 2>/dev/null || true
rm -rf package/lucky feeds/luci/applications/luci-app-lucky package/feeds/luci/luci-app-lucky 2>/dev/null || true

echo "=== [LEDE 7.3 HONK Part 1] 同步 SmartDNS (PikuZheng 增强上游) ==="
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

echo "=== [LEDE 7.3 HONK Part 1] 更新 Golang 与 v2ray-geodata ==="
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

v2_geoip_tag="$(git ls-remote --tags --refs https://github.com/v2fly/geoip.git 2>/dev/null | grep -oE 'refs/tags/[0-9]{8,}$' | sed 's#refs/tags/##' | sort -V | tail -n 1 || true)"
v2_geosite_tag="$(git ls-remote --tags --refs https://github.com/v2fly/domain-list-community.git 2>/dev/null | grep -oE 'refs/tags/[0-9]{8,}$' | sed 's#refs/tags/##' | sort -V | tail -n 1 || true)"
for v2geo_mk in feeds/packages/net/v2ray-geodata/Makefile package/feeds/packages/v2ray-geodata/Makefile; do
    if [ -f "$v2geo_mk" ]; then
        [ -n "${v2_geoip_tag}" ] && sed -i "s/^GEOIP_VER:=.*/GEOIP_VER:=${v2_geoip_tag}/g" "$v2geo_mk" 2>/dev/null || true
        [ -n "${v2_geosite_tag}" ] && sed -i "s/^GEOSITE_VER:=.*/GEOSITE_VER:=${v2_geosite_tag}/g" "$v2geo_mk" 2>/dev/null || true
        sed -i 's/^[[:space:]]*HASH:=.*/  HASH:=skip/g' "$v2geo_mk" 2>/dev/null || true
        sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$v2geo_mk" 2>/dev/null || true
    fi
done
echo "=== [LEDE 7.3 HONK Part 1] 完成 ==="
