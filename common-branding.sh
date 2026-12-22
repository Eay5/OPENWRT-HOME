#!/bin/bash
# 统一为各固件注入专属 Logo (PNG)、浏览器 Icon (ICO) 及规范化主机名
# 用法: apply_firmware_branding "<logo_basename>" "<target_hostname>" "<repo_root>"
# 例如: apply_firmware_branding "EAY-Core" "EAY-core" "${script_dir}"

apply_firmware_branding() {
    local logo_base="$1"
    local target_host="$2"
    local repo_root="$3"

    local ico_src="${repo_root}/logo/${logo_base}.ico"
    local png_src="${repo_root}/logo/${logo_base}.png"

    if [ ! -f "${ico_src}" ] || [ ! -f "${png_src}" ]; then
        echo "WARNING: Branding assets missing for ${logo_base} (${ico_src} / ${png_src}), skipping."
        return 0
    fi

    echo "=== [Branding] 应用专属 Logo/Icon (${logo_base}) -> Hostname=${target_host} ==="

    # 1. 注入全局及 Argon 静态资源目录（/www/favicon.ico + /www/luci-static/argon/...）
    mkdir -p files/www/luci-static/argon/branding files/www/luci-static/argon/icon files/www/luci-static/argon/img
    cp -f "${ico_src}" files/www/favicon.ico
    cp -f "${ico_src}" files/www/luci-static/argon/favicon.ico
    cp -f "${ico_src}" files/www/luci-static/argon/branding/favicon.ico
    cp -f "${png_src}" files/www/luci-static/argon/branding/logo.png
    cp -f "${png_src}" files/www/luci-static/argon/branding/login-logo.png
    cp -f "${png_src}" files/www/luci-static/argon/branding/favicon.png
    cp -f "${png_src}" files/www/luci-static/argon/branding/browser-icon.png
    cp -f "${png_src}" files/www/luci-static/argon/img/brand-logo.png

    # 2. 替换 package/luci-theme-argon 源码中的默认图标并动态适配 Argon v3 模板与品牌目录
    if [ -d "package/luci-theme-argon" ]; then
        find package/luci-theme-argon -type f -name "favicon.ico" -exec cp -f "${ico_src}" {} \; 2>/dev/null || true
        find package/luci-theme-argon -type f \( \
            -name "favicon*.png" -o -name "apple-touch-icon*.png" \
            -o -name "android-chrome-*.png" -o -name "mstile-*.png" \
            -o -name "icon-*.png" \
        \) -exec cp -f "${png_src}" {} \; 2>/dev/null || true

        python3 - "${ico_src}" "${png_src}" << 'PYEOF'
import os, re, shutil, sys

ico_src, png_src = sys.argv[1], sys.argv[2]
argon_dir = "package/luci-theme-argon"
branding_out = "files/www/luci-static/argon/branding"
os.makedirs(branding_out, exist_ok=True)

# 2.1 扫描 Argon 模板中所有引用的 branding/<filename> 并自动填充
referenced = set()
for root, _, files in os.walk(argon_dir):
    for fn in files:
        if not fn.endswith((".ut", ".htm", ".html", ".js", ".uc", ".lua", ".css")):
            continue
        fp = os.path.join(root, fn)
        try:
            text = open(fp, "r", encoding="utf-8", errors="ignore").read()
        except Exception:
            continue
        for m in re.findall(r"branding/([A-Za-z0-9._-]+\.(?:png|ico))", text):
            referenced.add(m)

for name in sorted(referenced):
    dst = os.path.join(branding_out, name)
    shutil.copyfile(ico_src if name.endswith(".ico") else png_src, dst)
    print(f"  -> Auto-populated Argon branding asset: {dst}")

# 2.2 在 Argon 侧边栏 brand 链接中嵌入专属 Logo 图片（避免重复注入）
logo_img_tag = '<img src="{{ media }}/branding/logo.png" alt="logo" style="height:24px;width:auto;vertical-align:middle;margin-right:8px;border-radius:4px;">'
for root, _, files in os.walk(argon_dir):
    for fn in files:
        if fn not in ("header.ut", "header.htm"):
            continue
        fp = os.path.join(root, fn)
        text = open(fp, "r", encoding="utf-8", errors="ignore").read()
        if "branding/logo.png" in text:
            continue
        new_text, count = re.subn(
            r'(<a[^>]*class="[^"]*\bbrand\b[^"]*"[^>]*>)',
            r'\1' + logo_img_tag,
            text,
            count=1,
        )
        if count > 0:
            open(fp, "w", encoding="utf-8").write(new_text)
            print(f"  -> Patched sidebar brand logo in {fp}")
PYEOF
    fi

    # 3. 首次开机/保留配置升级时，将历史旧主机名自动统一为规范命名（EAY 大写，横杠后小写）
    mkdir -p files/etc/uci-defaults
    cat << EOF > files/etc/uci-defaults/99z-eay-hostname-norm
#!/bin/sh
if uci -q get system.@system[0] >/dev/null 2>&1; then
	cur_host="\$(uci -q get system.@system[0].hostname 2>/dev/null || true)"
	case "\$cur_host" in
		""|"OpenWrt"|"ImmortalWrt"|"LEDE"|"EAY"|"EAY-Core"|"EAY-Proxy"|"EAY-LUCKY"|"EAY-Lucky"|"EAY-HONK"|"EAY-Honk")
			uci -q set system.@system[0].hostname='${target_host}'
			uci -q commit system
			;;
	esac
fi
exit 0
EOF
    chmod +x files/etc/uci-defaults/99z-eay-hostname-norm
    echo "Branding applied: logo=${logo_base}.png, icon=${logo_base}.ico, hostname=${target_host}"
}
