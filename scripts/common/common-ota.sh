#!/bin/bash
# 在 OpenWrt/LEDE 编译期注入 EAY-OTA 客户端、公钥与 /cgi-bin/luci/admin/system/flash 页面集成
# 用法 (在 openwrt/ 源码根目录下执行):
#   bash "$GITHUB_WORKSPACE/scripts/common/common-ota.sh" "<ota_profile>" "<firmware_name>" "<repo>" "<build_ts>"
set -euo pipefail

OTA_PROFILE="${1:?missing ota_profile}"
OTA_FIRMWARE_NAME="${2:?missing firmware_name}"
OTA_REPO="${3:-Eay5/OPENWRT-HOME}"
OTA_BUILD_TS="${4:-$(date +%Y%m%d%H%M%S)}"

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"

echo "=== [EAY-OTA] 注入 OTA 客户端与 /system/flash 升级卡片 (profile=${OTA_PROFILE}, ts=${OTA_BUILD_TS}) ==="

# 1. 复制 overlays/ota 到 files/
if [ -d "${repo_root}/overlays/ota" ]; then
    mkdir -p files
    cp -a "${repo_root}/overlays/ota/." files/
    chmod +x files/usr/bin/eay-ota files/usr/libexec/rpcd/eay-ota files/etc/uci-defaults/99-eay-ota 2>/dev/null || true
fi

# 2. 写入构建期元数据 /etc/ota/meta.conf
mkdir -p files/etc/ota
cat > files/etc/ota/meta.conf <<EOF
OTA_REPO="${OTA_REPO}"
OTA_PROFILE="${OTA_PROFILE}"
OTA_BUILD_TS="${OTA_BUILD_TS}"
OTA_FIRMWARE_NAME="${OTA_FIRMWARE_NAME}"
EOF

# 3. 从环境变量 OTA_SIGNING_KEY 动态派生 Ed25519 公钥写入 /etc/ota/pubkey.pem（私钥绝不落地到 files/）
rm -f files/etc/ota/pubkey.pem
if [ -n "${OTA_SIGNING_KEY:-}" ]; then
    tmp_key="$(mktemp)"
    chmod 600 "${tmp_key}"
    python3 - "${tmp_key}" <<'PYKEY'
import os, re, sys
raw = os.environ.get("OTA_SIGNING_KEY", "").replace("\r\n", "\n").replace("\r", "\n").strip()
if "\\n" in raw and "\n" not in raw:
    raw = raw.replace("\\n", "\n")
m = re.search(r"(-----BEGIN [A-Z0-9 ]+-----)(.*?)(-----END [A-Z0-9 ]+-----)", raw, re.DOTALL)
if m:
    b64 = re.sub(r"\s+", "", m.group(2))
    wrapped = "\n".join(b64[i:i+64] for i in range(0, len(b64), 64))
    out = f"{m.group(1)}\n{wrapped}\n{m.group(3)}\n"
else:
    out = raw + "\n"
open(sys.argv[1], "w", encoding="utf-8", newline="\n").write(out)
PYKEY
    if openssl pkey -in "${tmp_key}" -pubout -out files/etc/ota/pubkey.pem 2>/dev/null; then
        echo "  -> Ed25519 公钥已从 OTA_SIGNING_KEY 派生并注入 /etc/ota/pubkey.pem"
    else
        echo "  -> WARNING: OTA_SIGNING_KEY 格式无效，已跳过公钥注入"
        rm -f files/etc/ota/pubkey.pem
    fi
    rm -f "${tmp_key}"
else
    echo "  -> 未配置 OTA_SIGNING_KEY Secret，已跳过公钥注入（仅启用 SHA-256 + URL 白名单校验）"
fi

# 4. 无侵入补丁 LuCI 原生 view/system/flash.js，在「系统 -> 备份与升级」顶部挂载 EAY OTA 卡片
python3 - <<'PYEOF'
import os, re, shutil

candidates = [
    "feeds/luci/modules/luci-mod-system/htdocs/luci-static/resources/view/system/flash.js",
    "package/feeds/luci/luci-mod-system/htdocs/luci-static/resources/view/system/flash.js",
]

patched_src = None
for fp in candidates:
    if not os.path.isfile(fp):
        continue
    text = open(fp, "r", encoding="utf-8", errors="ignore").read()
    if "eayota" in text:
        patched_src = fp
        print(f"  -> flash.js already patched: {fp}")
        continue

    req_matches = list(re.finditer(r"^\s*'require\s+[^']+';\s*$", text, re.MULTILINE))
    if not req_matches:
        print(f"  -> WARNING: no 'require' directive found in {fp}, skipping")
        continue
    last_req = req_matches[-1]
    text = text[:last_req.end()] + "\n'require eayota';" + text[last_req.end():]

    m_ext = re.search(r"return\s+view\.extend\s*\(\s*\{", text)
    idx = text.rfind("});")
    if m_ext and idx != -1:
        text = re.sub(
            r"return\s+view\.extend\s*\(\s*\{",
            "var _eayFlashDef = ({",
            text,
            count=1,
        )
        idx = text.rfind("});")
        wrapper = """});
var _origEayRender = _eayFlashDef.render;
_eayFlashDef.render = function() {
	var res = _origEayRender.apply(this, arguments);
	return Promise.resolve(res).then(function(node) {
		try {
			if (typeof eayota !== 'undefined' && eayota && typeof eayota.renderPanel === 'function' && node) {
				var panel = eayota.renderPanel();
				var targetSec = null;
				if (node.querySelectorAll) {
					var headings = node.querySelectorAll('h3');
					for (var i = 0; i < headings.length; i++) {
						var txt = (headings[i].textContent || '').trim();
						if (/刷写|升级|Flash/i.test(txt) && !/备份|Backup/i.test(txt)) {
							targetSec = headings[i].parentNode;
							break;
						}
					}
					if (!targetSec) {
						var actionsTab = node.querySelector('[data-tab="actions"]');
						var secs = (actionsTab || node).querySelectorAll('.cbi-section');
						if (secs.length > 0)
							targetSec = secs[secs.length - 1];
					}
				}
				if (targetSec) {
					var secNode = targetSec.querySelector('.cbi-section-node');
					(secNode || targetSec).appendChild(panel);
				} else if (node.appendChild) {
					node.appendChild(panel);
				}
			}
		} catch (err) {}
		return node;
	});
};
return view.extend(_eayFlashDef);
"""
        text = text[:idx] + wrapper + text[idx + 3:]
        open(fp, "w", encoding="utf-8", newline="\n").write(text)
        patched_src = fp
        print(f"  -> Patched LuCI flash.js successfully: {fp}")
    else:
        print(f"  -> WARNING: could not locate view.extend in {fp}")

if patched_src:
    dst = "files/www/luci-static/resources/view/system/flash.js"
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copyfile(patched_src, dst)
    print(f"  -> Mirrored patched flash.js to {dst}")
PYEOF

echo "EAY-OTA build-time injection completed."
