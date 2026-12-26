#!/usr/bin/env python3
"""
EAY-OTA CI 签名清单生成与发布脚本：
1. 确保固定 Release `ota-manifests` 存在
2. 读取上一版 `latest-<target>.json`，自动对比内核与核心组件版本 + 提取本仓库中文 git 提交日志
3. 对 (target, kernel, build_ts, sha256) 进行 Ed25519 签名（若配置了 OTA_SIGNING_KEY Secret）
4. 将 `latest-<target>.json` 上传覆盖到固定 Release `ota-manifests`
"""
import base64
import datetime
import hashlib
import hmac
import http.client
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

TRACKED_PACKAGES = [
    ("sing-box", "Sing-box 代理核心"),
    ("adguardhome", "AdGuardHome 广告过滤"),
    ("smartdns", "SmartDNS 智能解析"),
    ("lucky", "Lucky 内网穿透"),
    ("luci-app-homeproxy", "HomeProxy 代理界面"),
    ("honk", "HONK (eBPF) 透明代理"),
    ("luci-app-honk", "HONK 管理界面"),
    ("luci-theme-argon", "Argon 主题界面"),
    ("dockerd", "Docker 容器引擎"),
    ("dnsmasq-full", "Dnsmasq DNS 服务"),
    ("firewall4", "Firewall4 防火墙"),
]

TRACKED_PKG_NAMES = {p for p, _ in TRACKED_PACKAGES}

MANIFEST_TAG = "ota-manifests"


def detect_openwrt_version(firmware_dir):
    """检测固件内置 OpenWrt 版本号，优先读取 rootfs 内 /etc/openwrt_release（与路由器运行时一致）。"""
    # 1. Search openwrt/build_dir/target-*/root-*/etc/openwrt_release
    search_roots = []
    if firmware_dir:
        cur = os.path.abspath(firmware_dir)
        for _ in range(8):
            if os.path.basename(cur) == "openwrt":
                search_roots.append(os.path.join(cur, "build_dir"))
                break
            parent = os.path.dirname(cur)
            if parent == cur:
                break
            cur = parent
    search_roots.append(os.path.join(os.getcwd(), "openwrt", "build_dir"))
    search_roots.append(os.path.join(os.getcwd(), "build_dir"))

    seen_roots = set()
    for bdir in search_roots:
        if not bdir or bdir in seen_roots or not os.path.isdir(bdir):
            continue
        seen_roots.add(bdir)
        try:
            for tentry in os.listdir(bdir):
                if not tentry.startswith("target-"):
                    continue
                tpath = os.path.join(bdir, tentry)
                if not os.path.isdir(tpath):
                    continue
                for rentry in os.listdir(tpath):
                    if not rentry.startswith("root-"):
                        continue
                    rel_file = os.path.join(tpath, rentry, "etc", "openwrt_release")
                    if not os.path.isfile(rel_file):
                        continue
                    rel, rev = "", ""
                    for line in open(rel_file, "r", encoding="utf-8", errors="ignore"):
                        line = line.strip()
                        if line.startswith("DISTRIB_RELEASE="):
                            rel = line.split("=", 1)[1].strip().strip("'\"").rstrip("-")
                        elif line.startswith("DISTRIB_REVISION="):
                            rev = line.split("=", 1)[1].strip().strip("'\"")
                    if rel and rel.upper() != "SNAPSHOT":
                        return rel
                    if rev:
                        return rev
                    if rel:
                        return rel
        except Exception:
            pass

    # 2. Fallback to profiles.json
    if firmware_dir:
        prof_path = os.path.join(firmware_dir, "profiles.json")
        if os.path.isfile(prof_path):
            try:
                data = json.loads(open(prof_path, "r", encoding="utf-8", errors="ignore").read())
                vnum = str(data.get("version_number", "") or "").strip().rstrip("-")
                vcode = str(data.get("version_code", "") or "").strip()
                if vnum and vnum.upper() != "SNAPSHOT":
                    return vnum
                if vcode:
                    return vcode
                if vnum:
                    return vnum
            except Exception:
                pass

        # 3. Fallback to version.buildinfo
        vinfo_path = os.path.join(firmware_dir, "version.buildinfo")
        if os.path.isfile(vinfo_path):
            try:
                for line in open(vinfo_path, "r", encoding="utf-8", errors="ignore"):
                    line = line.strip()
                    if line:
                        return line
            except Exception:
                pass

    return ""


def run_cmd(cmd, check=True, capture=True):
    return subprocess.run(
        cmd,
        check=check,
        text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
    )


def ensure_ota_release(repo):
    r = run_cmd(["gh", "release", "view", MANIFEST_TAG, "--repo", repo], check=False)
    if r.returncode == 0:
        return
    print(f"Creating fixed OTA manifest release '{MANIFEST_TAG}'...")
    notes = (
        "## 🔐 EAY-OTA 固件签名清单频道（请勿手动删除）\n\n"
        "本 Release 仅存放各固件对应的 `latest-<target>.json` 签名更新清单与上游巡检快照 `upstream-state.json`，"
        "供路由器 `/cgi-bin/luci/admin/system/flash` 页面与 `/usr/bin/eay-ota` 自动检测更新与 Ed25519 验签。\n"
    )
    run_cmd(
        [
            "gh",
            "release",
            "create",
            MANIFEST_TAG,
            "--repo",
            repo,
            "--title",
            "🔐 EAY-OTA 签名更新清单频道 (自动维护 · 勿删)",
            "--notes",
            notes,
        ],
        check=True,
    )


def fetch_prev_manifest(repo, target):
    url = f"https://github.com/{repo}/releases/download/{MANIFEST_TAG}/latest-{target}.json"
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "eay-ota-ci"})
        with urllib.request.urlopen(req, timeout=15) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None


def parse_build_manifest(firmware_dir):
    components = {}
    if not os.path.isdir(firmware_dir):
        return components
    manifest_files = [f for f in os.listdir(firmware_dir) if f.endswith(".manifest")]
    if not manifest_files:
        return components
    fp = os.path.join(firmware_dir, manifest_files[0])
    try:
        for line in open(fp, "r", encoding="utf-8", errors="ignore"):
            parts = line.strip().split(" - ", 1)
            if len(parts) == 2:
                pkg, ver = parts[0].strip(), parts[1].strip()
                if pkg in TRACKED_PKG_NAMES:
                    components[pkg] = ver
    except Exception:
        pass
    return components


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest().lower()


def normalize_pem(raw_text):
    """兼容单行粘贴、CRLF、转义 \\n 等常见 GitHub Secret 格式问题，规范化为标准 PEM"""
    s = raw_text.replace("\r\n", "\n").replace("\r", "\n").strip()
    if "\\n" in s and "\n" not in s:
        s = s.replace("\\n", "\n")
    m = re.search(r"(-----BEGIN [A-Z0-9 ]+-----)(.*?)(-----END [A-Z0-9 ]+-----)", s, re.DOTALL)
    if m:
        header, body, footer = m.group(1), m.group(2), m.group(3)
        b64 = re.sub(r"\s+", "", body)
        wrapped = "\n".join(b64[i:i + 64] for i in range(0, len(b64), 64))
        return f"{header}\n{wrapped}\n{footer}\n", header
    return s + "\n", (s.splitlines()[0][:40] if s else "")


def sign_payload(signing_key_pem, target, kernel, build_ts, sha256_hex):
    if not signing_key_pem or not signing_key_pem.strip():
        return ""
    norm_pem, header = normalize_pem(signing_key_pem)
    msg = f"openwrt-eay-ota\ntarget={target}\nkernel={kernel}\nbuild_ts={build_ts}\nsha256={sha256_hex}\n"
    with tempfile.TemporaryDirectory() as td:
        key_path = os.path.join(td, "key.pem")
        msg_path = os.path.join(td, "msg.txt")
        sig_path = os.path.join(td, "sig.bin")
        with open(key_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(norm_pem)
        os.chmod(key_path, 0o600)
        with open(msg_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(msg)
        r = run_cmd(
            [
                "openssl",
                "pkeyutl",
                "-sign",
                "-rawin",
                "-inkey",
                key_path,
                "-in",
                msg_path,
                "-out",
                sig_path,
            ],
            check=False,
        )
        if r.returncode != 0:
            err_msg = (r.stderr or r.stdout or "").strip()
            print(f"::warning::Ed25519 签名失败 (header={header}): {err_msg}。请检查 GitHub Secret OTA_SIGNING_KEY 是否为完整的 Ed25519 私钥 (openssl genpkey -algorithm ED25519)。本次将回退为无签名清单发布。")
            return ""
        sig_bytes = open(sig_path, "rb").read()
        return base64.b64encode(sig_bytes).decode("ascii")


def build_changelog(prev, kernel, openwrt_ver, components, repo_commit):
    """仅记录相对上一版实际发生变化的条目，不生成任何基线或未变化占位文案。"""
    lines = []

    prev_kernel = (prev or {}).get("kernel", "")
    if prev_kernel and kernel and prev_kernel != kernel:
        lines.append(f"Linux 内核：{prev_kernel} → {kernel}")

    prev_openwrt = (prev or {}).get("openwrt_version", "")
    if prev_openwrt and openwrt_ver and prev_openwrt != openwrt_ver:
        lines.append(f"OpenWrt 版本：{prev_openwrt} → {openwrt_ver}")

    prev_comps = (prev or {}).get("components", {}) or {}
    for pkg, zh_name in TRACKED_PACKAGES:
        new_v = components.get(pkg)
        old_v = prev_comps.get(pkg)
        if new_v and old_v and new_v != old_v:
            lines.append(f"{zh_name}：{old_v} → {new_v}")

    # 本仓库中文提交记录（仅对比上次发布时的 commit 有新提交时才追加）
    prev_commit = (prev or {}).get("repo_commit", "")
    if prev_commit and repo_commit and prev_commit != repo_commit:
        try:
            r = run_cmd(
                ["git", "log", f"{prev_commit}..HEAD", "--no-merges", "--pretty=format:%s", "-n", "8"],
                check=False,
            )
            if r.returncode == 0 and r.stdout.strip():
                for subj in r.stdout.strip().splitlines():
                    subj = subj.strip()
                    if subj:
                        entry = f"固件优化：{subj}"
                        if entry not in lines:
                            lines.append(entry)
        except Exception:
            pass

    return lines


def s3_put_file(
    endpoint,
    bucket,
    key,
    file_path,
    access_key,
    secret_key,
    content_type,
    sha256_hex=None,
    cache_control=None,
    region="us-east-1",
):
    """使用纯 Python 标准库实现 AWS SigV4 Path-Style 流式上传，兼容 RustFS / MinIO / R2 / 缤纷云等。"""
    parsed = urllib.parse.urlsplit(endpoint.strip())
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        print(f"::warning::S3 endpoint 无效 ({endpoint})，跳过对象存储上传。")
        return False

    hostname = parsed.hostname
    port = parsed.port
    default_port = 443 if parsed.scheme == "https" else 80
    if port and port != default_port:
        host_header = f"{hostname}:{port}"
        conn_port = port
    else:
        host_header = hostname
        conn_port = default_port

    base_path = parsed.path.rstrip("/")
    clean_bucket = bucket.strip("/")
    clean_key = key.lstrip("/")
    encoded_key = urllib.parse.quote(clean_key, safe="/")
    raw_uri = f"/{clean_bucket}/{encoded_key}"
    if base_path and not base_path.endswith(f"/{clean_bucket}"):
        uri_path = f"{base_path}{raw_uri}"
    elif base_path and base_path.endswith(f"/{clean_bucket}"):
        uri_path = f"{base_path}/{encoded_key}"
    else:
        uri_path = raw_uri

    payload_hash = (sha256_hex or sha256_file(file_path)).lower()
    file_size = os.path.getsize(file_path)

    def _hmac_sha256(k, msg):
        return hmac.new(k, msg.encode("utf-8"), hashlib.sha256).digest()

    for attempt in range(1, 4):
        conn = None
        try:
            now = datetime.datetime.now(datetime.timezone.utc)
            amz_date = now.strftime("%Y%m%dT%H%M%SZ")
            date_stamp = now.strftime("%Y%m%d")

            canonical_headers = (
                f"host:{host_header}\n"
                f"x-amz-content-sha256:{payload_hash}\n"
                f"x-amz-date:{amz_date}\n"
            )
            signed_headers = "host;x-amz-content-sha256;x-amz-date"
            canonical_request = (
                f"PUT\n{uri_path}\n\n{canonical_headers}\n{signed_headers}\n{payload_hash}"
            )
            scope = f"{date_stamp}/{region}/s3/aws4_request"
            string_to_sign = (
                f"AWS4-HMAC-SHA256\n{amz_date}\n{scope}\n"
                f"{hashlib.sha256(canonical_request.encode('utf-8')).hexdigest()}"
            )

            k_date = _hmac_sha256(("AWS4" + secret_key).encode("utf-8"), date_stamp)
            k_region = _hmac_sha256(k_date, region)
            k_service = _hmac_sha256(k_region, "s3")
            k_signing = _hmac_sha256(k_service, "aws4_request")
            signature = hmac.new(
                k_signing, string_to_sign.encode("utf-8"), hashlib.sha256
            ).hexdigest()

            auth_header = (
                f"AWS4-HMAC-SHA256 Credential={access_key}/{scope}, "
                f"SignedHeaders={signed_headers}, Signature={signature}"
            )

            headers = {
                "Host": host_header,
                "Content-Type": content_type,
                "Content-Length": str(file_size),
                "x-amz-content-sha256": payload_hash,
                "x-amz-date": amz_date,
                "Authorization": auth_header,
            }
            if cache_control:
                headers["Cache-Control"] = cache_control

            if parsed.scheme == "https":
                conn = http.client.HTTPSConnection(hostname, conn_port, timeout=180)
            else:
                conn = http.client.HTTPConnection(hostname, conn_port, timeout=180)

            conn.putrequest("PUT", uri_path, skip_host=True, skip_accept_encoding=True)
            for hk, hv in headers.items():
                conn.putheader(hk, hv)
            conn.endheaders()

            with open(file_path, "rb") as f:
                while True:
                    chunk = f.read(1024 * 1024)
                    if not chunk:
                        break
                    conn.send(chunk)

            resp = conn.getresponse()
            resp_body = resp.read(2048).decode("utf-8", errors="ignore").strip()
            if 200 <= resp.status < 300:
                print(
                    f"S3 upload OK: {uri_path} ({file_size} bytes, HTTP {resp.status})"
                )
                return True
            print(
                f"::warning::S3 upload failed (attempt {attempt}/3) for {uri_path}: "
                f"HTTP {resp.status} {resp.reason} {resp_body}"
            )
        except Exception as e:
            print(
                f"::warning::S3 upload exception (attempt {attempt}/3) for {uri_path}: {e}"
            )
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass
        if attempt < 3:
            time.sleep(attempt * 3)
    return False


def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    profile = os.environ["OTA_PROFILE"]
    kernel = os.environ["KERNEL_VERSION"]
    build_ts = os.environ["OTA_BUILD_TS"]
    release_tag = os.environ["RELEASE_TAG"]
    firmware_dir = os.environ["FIRMWARE"]
    custom_tag = os.environ.get("CUSTOM_TAG", "").strip()
    signing_key = os.environ.get("OTA_SIGNING_KEY", "").strip()
    repo_commit = os.environ.get("GITHUB_SHA", "")[:12]

    s3_endpoint = os.environ.get("OTA_S3_ENDPOINT", "").strip().rstrip("/")
    s3_bucket = os.environ.get("OTA_S3_BUCKET", "").strip().strip("/")
    s3_ak = os.environ.get("OTA_S3_ACCESS_KEY", "").strip()
    s3_sk = os.environ.get("OTA_S3_SECRET_KEY", "").strip()
    s3_public = os.environ.get("OTA_S3_PUBLIC_URL", "").strip().rstrip("/")
    s3_enabled = all([s3_endpoint, s3_bucket, s3_ak, s3_sk])
    if s3_enabled and not s3_public:
        s3_public = f"{s3_endpoint}/{s3_bucket}"

    ensure_ota_release(repo)
    components = parse_build_manifest(firmware_dir)
    openwrt_ver = detect_openwrt_version(firmware_dir)
    print(f"Detected OpenWrt version: {openwrt_ver or '(unknown)'}")

    variants = []
    for fname in sorted(os.listdir(firmware_dir)):
        if fname.endswith("-squashfs-combined-efi.img.gz") or fname.endswith("squashfs-combined-efi.img.gz"):
            variants.append(("efi", fname))
        elif fname.endswith("-squashfs-combined.img.gz") or fname.endswith("squashfs-combined.img.gz"):
            variants.append(("legacy", fname))

    if not variants:
        print(f"WARNING: No squashfs-combined*.img.gz found in {firmware_dir}, skipping OTA manifest publish.")
        return

    changelog = []
    with tempfile.TemporaryDirectory() as td:
        for boot_mode, fname in variants:
            target = f"{profile}-{boot_mode}"
            fpath = os.path.join(firmware_dir, fname)
            file_size = os.path.getsize(fpath)
            sha = sha256_file(fpath)
            sig = sign_payload(signing_key, target, kernel, build_ts, sha)
            prev = fetch_prev_manifest(repo, target)
            changelog = build_changelog(prev, kernel, openwrt_ver, components, repo_commit)

            cloud_url = ""
            if s3_enabled:
                fw_key = f"firmware/{target}.img.gz"
                print(f"Uploading firmware to S3/RustFS as {fw_key} ({file_size} bytes)...")
                if s3_put_file(
                    s3_endpoint,
                    s3_bucket,
                    fw_key,
                    fpath,
                    s3_ak,
                    s3_sk,
                    content_type="application/gzip",
                    sha256_hex=sha,
                ):
                    cloud_url = f"{s3_public}/{fw_key}"

            manifest = {
                "target": target,
                "profile": profile,
                "boot_mode": boot_mode,
                "kernel": kernel,
                "openwrt_version": openwrt_ver,
                "build_ts": build_ts,
                "repo_commit": repo_commit,
                "custom_tag": custom_tag,
                "file_name": fname,
                "file_size": file_size,
                "url": f"https://github.com/{repo}/releases/download/{release_tag}/{fname}",
                "cloud_url": cloud_url,
                "sha256": sha,
                "signature": sig,
                "signed": bool(sig),
                "components": components,
                "changelog": changelog,
                "notes_url": f"https://github.com/{repo}/releases/tag/{release_tag}",
            }

            out_path = os.path.join(td, f"latest-{target}.json")
            with open(out_path, "w", encoding="utf-8", newline="\n") as f:
                json.dump(manifest, f, ensure_ascii=False, indent=2)
                f.write("\n")

            print(f"Uploading latest-{target}.json (kernel={kernel}, signed={bool(sig)}) to {MANIFEST_TAG}...")
            run_cmd(
                [
                    "gh",
                    "release",
                    "upload",
                    MANIFEST_TAG,
                    out_path,
                    "--repo",
                    repo,
                    "--clobber",
                ],
                check=True,
            )

            if s3_enabled:
                manifest_key = f"latest-{target}.json"
                print(f"Uploading {manifest_key} to S3/RustFS...")
                s3_put_file(
                    s3_endpoint,
                    s3_bucket,
                    manifest_key,
                    out_path,
                    s3_ak,
                    s3_sk,
                    content_type="application/json; charset=utf-8",
                    cache_control="no-cache",
                )

    print("OTA manifests published successfully.")

    # 同步把中文更新日志追加到本次固件的 GitHub Release 页面正文中
    try:
        r = run_cmd(["gh", "release", "view", release_tag, "--repo", repo, "--json", "body"], check=False)
        if r.returncode == 0 and r.stdout.strip():
            body = json.loads(r.stdout).get("body", "") or ""
            if "## 📝 本次更新日志" not in body and variants and changelog:
                # 仅在确实有变更条目时才追加中文更新日志
                cl_md = "## 📝 本次更新日志\n" + "\n".join(f"- {item}" for item in changelog) + "\n\n"
                new_body = cl_md + body
                with tempfile.NamedTemporaryFile("w", encoding="utf-8", delete=False, suffix=".md") as nf:
                    nf.write(new_body)
                    nf_path = nf.name
                try:
                    run_cmd(["gh", "release", "edit", release_tag, "--repo", repo, "--notes-file", nf_path], check=False)
                    print(f"Prepended Chinese changelog to Release {release_tag}.")
                finally:
                    os.unlink(nf_path)
    except Exception as e:
        print(f"WARNING: failed to append changelog to release body: {e}")


if __name__ == "__main__":
    main()

