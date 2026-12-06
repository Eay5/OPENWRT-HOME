#!/bin/bash
# LEDE 6.18 LUCKY 极简内网穿透版 独立 Part 1 脚本 (严格遵循 coolsnowwolf/lede 规范)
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

echo "=== [LEDE 6.18 LUCKY Part 1] 更新 LEDE 官方 Feeds ==="
sed -i '\|^src-git helloworld |d' feeds.conf.default 2>/dev/null || true
cat feeds.conf.default
./scripts/feeds update -a

# 清理与 Lucky 无关的代理/DNS包
rm -rf package/homeproxy feeds/luci/applications/luci-app-homeproxy package/feeds/luci/luci-app-homeproxy 2>/dev/null || true
rm -rf package/smartdns package/luci-app-smartdns feeds/luci/applications/luci-app-smartdns package/feeds/luci/luci-app-smartdns 2>/dev/null || true
rm -rf feeds/packages/net/sing-box package/feeds/packages/sing-box package/openwrt-honk package/honk 2>/dev/null || true

echo "=== [LEDE 6.18 LUCKY Part 1] 同步 Argon 主题最新上游 ==="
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

echo "=== [LEDE 6.18 LUCKY Part 1] 更新 Golang 并拉取 gdy666/luci-app-lucky ==="
golang_branch="$(git ls-remote --heads https://github.com/sbwml/packages_lang_golang.git 2>/dev/null | grep -o 'refs/heads/[0-9]\+\.x' | sed 's#refs/heads/##' | sort -V | tail -n 1 || true)"
golang_branch="${golang_branch:-27.x}"
rm -rf feeds/packages/lang/golang package/feeds/packages/golang 2>/dev/null || true
safe_git_clone "https://github.com/sbwml/packages_lang_golang" "feeds/packages/lang/golang" "${golang_branch}"
if [ -f feeds/packages/lang/golang/golang-build.sh ]; then
    sed -i '1a export GOEXPERIMENT=none\nexport GOAMD64=v2' feeds/packages/lang/golang/golang-build.sh 2>/dev/null || true
fi
for mk in feeds/packages/lang/golang/golang-package.mk feeds/packages/lang/golang/golang-values.mk; do
    if [ -f "$mk" ]; then
        sed -i 's/GOENV=off/GOENV=off GOEXPERIMENT=none GOAMD64=v2/g' "$mk" 2>/dev/null || true
        sed -i 's/GOAMD64:=v1/GOAMD64:=v2/g' "$mk" 2>/dev/null || true
    fi
done

rm -rf feeds/luci/applications/luci-app-lucky package/feeds/luci/luci-app-lucky package/feeds/*/luci-app-lucky package/lucky 2>/dev/null || true
safe_git_clone "https://github.com/gdy666/luci-app-lucky.git" "package/lucky"
lucky_tag="$(git ls-remote --tags --refs https://github.com/gdy666/lucky.git 2>/dev/null | grep -oE 'refs/tags/v[0-9.]+$' | sed 's#refs/tags/v##' | sort -V | tail -n 1 || true)"
if [ -n "${lucky_tag}" ]; then
    for lucky_mk in package/lucky/lucky/Makefile package/lucky/luci-app-lucky/Makefile package/lucky/Makefile; do
        if [ -f "$lucky_mk" ]; then
            sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${lucky_tag}/g" "$lucky_mk" 2>/dev/null || true
            sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" "$lucky_mk" 2>/dev/null || true
            sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$lucky_mk" 2>/dev/null || true
            sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$lucky_mk" 2>/dev/null || true
        fi
    done
    echo "Lucky pinned: v${lucky_tag}"
fi
echo "=== [LEDE 6.18 LUCKY Part 1] 完成 ==="
