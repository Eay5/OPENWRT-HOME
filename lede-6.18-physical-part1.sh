#!/bin/bash
# LEDE 6.18 Physical 专属 Part 1：在标准 lede-6.18-part1.sh 基础上额外拉取 gdy666/luci-app-lucky 最新正式版
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "${script_dir}/lede-6.18-part1.sh"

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
    return 1
}

echo "=== [LEDE 6.18 Physical Part 1] 拉取 gdy666/luci-app-lucky 最新官方源码 ==="
rm -rf feeds/luci/applications/luci-app-lucky package/feeds/luci/luci-app-lucky 2>/dev/null || true
rm -rf feeds/*/luci-app-lucky package/feeds/*/luci-app-lucky package/lucky 2>/dev/null || true
safe_git_clone "https://github.com/gdy666/luci-app-lucky.git" "package/lucky"

lucky_tag="$(git ls-remote --tags --refs https://github.com/gdy666/lucky.git 2>/dev/null \
    | grep -oE 'refs/tags/v[0-9.]+$' \
    | sed 's#refs/tags/v##' \
    | sort -V \
    | tail -n 1 || true)"

if [ -n "${lucky_tag}" ]; then
    for lucky_mk in package/lucky/lucky/Makefile package/lucky/luci-app-lucky/Makefile package/lucky/Makefile; do
        if [ -f "$lucky_mk" ]; then
            sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${lucky_tag}/g" "$lucky_mk" 2>/dev/null || true
            sed -i "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/g" "$lucky_mk" 2>/dev/null || true
            sed -i 's/^PKG_HASH:=.*/PKG_HASH:=skip/g' "$lucky_mk" 2>/dev/null || true
            sed -i 's/^PKG_MIRROR_HASH:=.*/PKG_MIRROR_HASH:=skip/g' "$lucky_mk" 2>/dev/null || true
        fi
    done
    echo "Lucky pinned to upstream latest release: v${lucky_tag}"
fi

echo "LEDE 6.18 Physical Part 1 completed."
