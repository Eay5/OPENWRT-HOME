#!/bin/bash
# ImmortalWrt 6.18 Physical 专属 Part 1：在标准 6.18-part1.sh 基础上额外拉取 gdy666/luci-app-lucky 最新正式版
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
bash "${script_dir}/6.18-part1.sh"

source "${repo_root}/scripts/common/common-feed-setup.sh"

echo "=== [6.18 Physical Part 1] 拉取 gdy666/luci-app-lucky 最新官方源码 ==="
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

echo "6.18 Physical Part 1 completed."
