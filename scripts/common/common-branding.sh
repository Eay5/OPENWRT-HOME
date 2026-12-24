#!/bin/bash
# 统一为各固件注入专属 Logo (PNG)、浏览器 Icon (ICO) 及规范化主机名
# 用法: apply_firmware_branding "<logo_basename>" "<target_hostname>" "<repo_root>"
# 例如: apply_firmware_branding "EAY-Core" "EAY-core" "${script_dir}"

apply_firmware_branding() {
    local logo_base="$1"
    local target_host="$2"
    local repo_root="$3"

    local ico_src="${repo_root}/assets/logo/${logo_base}.ico"
    local png_src="${repo_root}/assets/logo/${logo_base}.png"

    if [ ! -f "${ico_src}" ] || [ ! -f "${png_src}" ]; then
        echo "WARNING: Branding assets missing for ${logo_base} (${ico_src} / ${png_src}), skipping."
        return 0
    fi

    # 根据固件类型确定专属主题强调色（与 Logo 同色相但采用低刺眼度、高对比度的现代 UI 质感色）
    local accent_hex=""
    local accent_rgb=""
    case "${logo_base}" in
        EAY-Lucky)
            accent_hex="#16a34a"
            accent_rgb="22, 163, 74"
            ;;
        EAY-Proxy)
            accent_hex="#7c3aed"
            accent_rgb="124, 58, 237"
            ;;
        EAY-Core|EAY)
            accent_hex="#2563eb"
            accent_rgb="37, 99, 235"
            ;;
    esac

    echo "=== [Branding] 应用专属 Logo/Icon (${logo_base}) -> Hostname=${target_host}, Accent=${accent_hex:-default} ==="

    # 1. 注入全局及 Argon 静态资源目录（/www/favicon.ico + /www/luci-static/argon/{branding,icon,img}/...）
    mkdir -p files/www/luci-static/argon/branding files/www/luci-static/argon/icon files/www/luci-static/argon/img
    cp -f "${ico_src}" files/www/favicon.ico
    cp -f "${ico_src}" files/www/luci-static/argon/favicon.ico
    cp -f "${ico_src}" files/www/luci-static/argon/icon/favicon.ico
    cp -f "${ico_src}" files/www/luci-static/argon/branding/favicon.ico
    cp -f "${png_src}" files/www/luci-static/argon/branding/logo.png
    cp -f "${png_src}" files/www/luci-static/argon/branding/login-logo.png
    cp -f "${png_src}" files/www/luci-static/argon/branding/favicon.png
    cp -f "${png_src}" files/www/luci-static/argon/branding/browser-icon.png
    cp -f "${png_src}" files/www/luci-static/argon/img/brand-logo.png
    for icon_png in favicon.png favicon-16x16.png favicon-32x32.png favicon-96x96.png apple-touch-icon.png android-chrome-192x192.png android-chrome-512x512.png ms-icon-144x144.png; do
        cp -f "${png_src}" "files/www/luci-static/argon/icon/${icon_png}"
    done

    # 2. 替换 package/luci-theme-argon 源码中的默认图标并动态适配 Argon v3 模板与品牌目录
    if [ -d "package/luci-theme-argon" ]; then
        find package/luci-theme-argon -type f -name "favicon.ico" -exec cp -f "${ico_src}" {} \; 2>/dev/null || true
        find package/luci-theme-argon -type f \( \
            -name "favicon*.png" -o -name "apple-touch-icon*.png" \
            -o -name "android-chrome-*.png" -o -name "mstile-*.png" \
            -o -name "icon-*.png" \
        \) -exec cp -f "${png_src}" {} \; 2>/dev/null || true

        python3 - "${ico_src}" "${png_src}" "${logo_base}" "${accent_hex}" "${accent_rgb}" << 'PYEOF'
import hashlib, os, re, shutil, sys

ico_src, png_src, logo_base, accent_hex, accent_rgb = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
argon_dir = "package/luci-theme-argon"
branding_out = "files/www/luci-static/argon/branding"
os.makedirs(branding_out, exist_ok=True)
png_hash = hashlib.md5(open(png_src, "rb").read()).hexdigest()[:8]
ico_hash = hashlib.md5(open(ico_src, "rb").read()).hexdigest()[:8]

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

# 2.1.5 强制替换所有 Argon 模板（含 head.ut / header.ut / sysauth.ut）中的浏览器标签页 icon 声明，
#       彻底移除旧版 Argon 默认 svg/png 图标引用并附加版本参数打破浏览器缓存
ver_tag = f"{logo_base.lower()}-{ico_hash}"
png_ver = f"{logo_base.lower()}-{png_hash}"
icon_links_ut = (
    f'<link rel="icon" type="image/x-icon" href="{{{{ media }}}}/branding/favicon.ico?v={ver_tag}">\n'
    f'<link rel="shortcut icon" type="image/x-icon" href="{{{{ media }}}}/branding/favicon.ico?v={ver_tag}">\n'
    f'<link rel="icon" type="image/png" href="{{{{ media }}}}/branding/favicon.png?v={png_ver}">\n'
    f'<link rel="apple-touch-icon" href="{{{{ media }}}}/branding/favicon.png?v={png_ver}">'
)
icon_links_htm = icon_links_ut.replace("{{ media }}", "<%=media%>")
icon_link_re = re.compile(
    r'<link\b[^>]*rel=["\'](?:shortcut\s+icon|icon|apple-touch-icon|mask-icon)["\'][^>]*>',
    re.IGNORECASE,
)

for root, _, files in os.walk(argon_dir):
    for fn in files:
        if not fn.endswith((".ut", ".htm", ".html")):
            continue
        fp = os.path.join(root, fn)
        text = open(fp, "r", encoding="utf-8", errors="ignore").read()
        if f"branding/favicon.ico?v={ver_tag}" in text:
            continue
        links_block = icon_links_htm if fn.endswith(".htm") else icon_links_ut
        replaced = [False]

        def _repl_icon(_m):
            if not replaced[0]:
                replaced[0] = True
                return links_block
            return ""

        new_text = icon_link_re.sub(_repl_icon, text)
        if not replaced[0] and "</head>" in new_text:
            new_text = new_text.replace("</head>", links_block + "\n</head>", 1)
            replaced[0] = True
        if replaced[0] and new_text != text:
            open(fp, "w", encoding="utf-8").write(new_text)
            print(f"  -> Replaced browser tab favicon links in {fp}")

# 2.2 侧边栏（首页）与登录页彻底去掉重复的文字标题，按容器宽度自适应缩放（防止宽幅 Logo 左侧裁切），并附带文件哈希防浏览器缓存
sidebar_logo_img = f'<img src="{{{{ media }}}}/branding/logo.png?v={png_ver}" alt="logo" style="width:100%;max-width:170px;height:auto;max-height:64px;display:block;margin:0 auto;object-fit:contain;">'
login_logo_img = f'<img src="{{{{ media }}}}/branding/logo.png?v={png_ver}" alt="logo" style="width:100%;max-width:250px;height:auto;max-height:105px;display:block;margin:0 auto;object-fit:contain;">'

for root, _, files in os.walk(argon_dir):
    for fn in files:
        if fn not in ("header.ut", "header.htm", "sysauth.ut", "sysauth.htm"):
            continue
        fp = os.path.join(root, fn)
        text = open(fp, "r", encoding="utf-8", errors="ignore").read()
        is_login = fn.startswith("sysauth")
        img_tag = login_logo_img if is_login else sidebar_logo_img

        # 替换 <a ... class="...brand..." ...>内部文字/旧图标</a> 为纯 Logo 图
        new_text, count = re.subn(
            r'(<a\b[^>]*class="[^"]*\bbrand\b[^"]*"[^>]*>)(.*?)(</a>)',
            r'\1' + img_tag + r'\3',
            text,
            flags=re.S,
        )
        # 兼容 Argon v3 登录页 <div class="brand">...<span class="...">{{ ...hostname... }}</span>...</div> 结构
        if is_login:
            new_text2, count2 = re.subn(
                r'(<div\b[^>]*class="[^"]*\bbrand\b[^"]*"[^>]*>)(.*?)(</div>)',
                r'\1' + img_tag + r'\3',
                new_text,
                flags=re.S,
            )
            if count2 > 0:
                new_text = new_text2
                count += count2

        # 兜底：若模板中仍存在独立的 brand-text / hostname 文本节点紧跟在 branding 图标旁，用 CSS 隐藏纯文字并放大 Logo；同时注入各固件专属强调色
        accent_css = ""
        if accent_hex and accent_rgb:
            accent_css = (
                f':root{{--primary:{accent_hex}!important;--dark-primary:{accent_hex}!important;--primary-rgb:{accent_rgb}!important;}}'
                f'.main .main-left .nav>li.active>a,.main .main-left .nav>li.slide.active>a,.main .main-left .nav>li>a.active{{background-color:rgb({accent_rgb})!important;color:#fff!important;}}'
                f'.main .main-left .nav .slide-menu li.active>a,.main .main-left .nav .slide-menu li>a.active{{color:rgb({accent_rgb})!important;font-weight:600!important;background-color:rgba({accent_rgb},0.10)!important;}}'
                f'.main .main-left .nav .slide-menu li.active>a::before{{background-color:rgb({accent_rgb})!important;}}'
                f'.login-page .cbi-button-apply,.login-page input[type="submit"],.login-page button[type="submit"],.cbi-button-apply,.cbi-button-save,.cbi-button-positive{{background-color:rgb({accent_rgb})!important;border-color:rgb({accent_rgb})!important;color:#fff!important;}}'
                f'.login-page .cbi-button-apply:hover,.login-page input[type="submit"]:hover,.login-page button[type="submit"]:hover,.cbi-button-apply:hover,.cbi-button-save:hover,.cbi-button-positive:hover{{filter:brightness(0.92)!important;}}'
            )
        css_patch = (
            '<style>'
            '.main-left .sidenav-header .brand{display:flex!important;align-items:center!important;justify-content:center!important;width:100%!important;box-sizing:border-box!important;font-size:0!important;padding:24px 14px 12px!important;margin:0!important;height:auto!important;overflow:visible!important;}'
            '.main-left .sidenav-header .brand img{width:100%!important;max-width:170px!important;height:auto!important;max-height:64px!important;margin:0 auto!important;object-fit:contain!important;}'
            '.login-page .login-container .brand,.login-page .login-form .brand,.login-page .brand{display:flex!important;align-items:center!important;justify-content:center!important;width:100%!important;max-width:100%!important;box-sizing:border-box!important;padding:32px 12px 12px!important;text-align:center!important;font-size:0!important;margin:12px 0 18px 0!important;height:auto!important;overflow:visible!important;left:0!important;transform:none!important;}'
            '.login-page .login-container .brand img,.login-page .login-form .brand img,.login-page .brand img{width:100%!important;max-width:250px!important;height:auto!important;max-height:105px!important;margin:0 auto!important;padding:0!important;object-fit:contain!important;flex-shrink:0!important;}'
            '.brand-text,.brand-title,.login-brand-text{display:none!important;}'
            + accent_css +
            '</style>'
        )
        if '</head>' in new_text and '.brand-text,.brand-title' not in new_text:
            new_text = new_text.replace('</head>', css_patch + '\n</head>', 1)
            count += 1
        elif '.brand-text,.brand-title' not in new_text and fn in ("header.ut", "header.htm", "sysauth.ut", "sysauth.htm"):
            new_text = css_patch + '\n' + new_text
            count += 1

        if count > 0 and new_text != text:
            open(fp, "w", encoding="utf-8").write(new_text)
            print(f"  -> Replaced brand text with pure logo image in {fp}")

# 2.3 将修改后的 Argon ucode 模板同步写入 files/usr/share/ucode/luci/template/themes/argon/，
#     确保在最终 rootfs 打包时 100% 覆盖任何缓存或上游包中的原版模板
tpl_src = os.path.join(argon_dir, "ucode", "template", "themes", "argon")
if os.path.isdir(tpl_src):
    tpl_dst = os.path.join("files", "usr", "share", "ucode", "luci", "template", "themes", "argon")
    os.makedirs(tpl_dst, exist_ok=True)
    for fn in os.listdir(tpl_src):
        if fn.endswith(".ut"):
            shutil.copyfile(os.path.join(tpl_src, fn), os.path.join(tpl_dst, fn))
    print(f"  -> Mirrored patched Argon templates into {tpl_dst}")
PYEOF
    fi

    # 3. 首次开机/保留配置升级时，将历史旧主机名自动统一为规范命名（EAY 大写，横杠后小写）并同步 Argon 主题主色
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
if [ -n "${accent_hex}" ] && uci -q get argon.@global[0] >/dev/null 2>&1; then
	uci -q set argon.@global[0].primary='${accent_hex}'
	uci -q set argon.@global[0].dark_primary='${accent_hex}'
	uci -q commit argon
fi
# 保留配置升级 (sysupgrade) 时 Argon 的 keep.d 会将旧版 branding/ 恢复并覆盖新固件图标，首启强制以 /rom 新固件为准
if [ -d /rom/www/luci-static/argon/branding ]; then
	mkdir -p /www/luci-static/argon/branding
	cp -f /rom/www/luci-static/argon/branding/* /www/luci-static/argon/branding/ 2>/dev/null || true
fi
if [ -d /rom/www/luci-static/argon/icon ]; then
	mkdir -p /www/luci-static/argon/icon
	cp -f /rom/www/luci-static/argon/icon/* /www/luci-static/argon/icon/ 2>/dev/null || true
fi
[ -f /rom/www/favicon.ico ] && cp -f /rom/www/favicon.ico /www/favicon.ico 2>/dev/null || true
exit 0
EOF
    chmod +x files/etc/uci-defaults/99z-eay-hostname-norm
    echo "Branding applied: logo=${logo_base}.png, icon=${logo_base}.ico, hostname=${target_host}"
}
