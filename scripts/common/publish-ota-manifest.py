#!/usr/bin/env python3
"""
EAY-OTA CI 签名清单生成与发布脚本：
1. 确保固定 Release `ota-manifests` 存在
2. 读取上一版 `latest-<target>.json`，自动对比内核与核心组件版本 + 提取本仓库中文 git 提交日志
3. 对 (target, kernel, build_ts, sha256) 进行 Ed25519 签名（若配置了 OTA_SIGNING_KEY Secret）
4. 将 `latest-<target>.json` 上传覆盖到固定 Release `ota-manifests`
"""
import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request

TRACKED_PACKAGES = [
    "sing-box",
    "adguardhome",
    "smartdns",
    "lucky",
    "luci-app-homeproxy",
    "honk",
    "luci-app-honk",
    "luci-theme-argon",
    "dockerd",
    "dnsmasq-full",
    "firewall4",
]

MANIFEST_TAG = "ota-manifests"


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
                if pkg in TRACKED_PACKAGES:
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


def sign_payload(signing_key_pem, target, kernel, build_ts, sha256_hex):
    if not signing_key_pem or not signing_key_pem.strip():
        return ""
    msg = f"openwrt-eay-ota\ntarget={target}\nkernel={kernel}\nbuild_ts={build_ts}\nsha256={sha256_hex}\n"
    with tempfile.TemporaryDirectory() as td:
        key_path = os.path.join(td, "key.pem")
        msg_path = os.path.join(td, "msg.txt")
        sig_path = os.path.join(td, "sig.bin")
        with open(key_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(signing_key_pem.strip() + "\n")
        os.chmod(key_path, 0o600)
        with open(msg_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(msg)
        run_cmd(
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
            check=True,
        )
        sig_bytes = open(sig_path, "rb").read()
        return base64.b64encode(sig_bytes).decode("ascii")


def build_changelog(prev, kernel, custom_tag, components, repo_commit):
    lines = []
    if custom_tag:
        lines.append(f"版本备注：{custom_tag}")

    prev_kernel = (prev or {}).get("kernel", "")
    if prev_kernel and prev_kernel != kernel:
        lines.append(f"内核升级：Linux {prev_kernel} → {kernel}")
    else:
        lines.append(f"内核版本：Linux {kernel}")

    prev_comps = (prev or {}).get("components", {}) or {}
    for pkg in TRACKED_PACKAGES:
        new_v = components.get(pkg)
        old_v = prev_comps.get(pkg)
        if new_v and old_v and new_v != old_v:
            lines.append(f"组件更新：{pkg} {old_v} → {new_v}")

    # 本仓库中文提交记录（对比上次发布时的 commit）
    prev_commit = (prev or {}).get("repo_commit", "")
    git_range = f"{prev_commit}..HEAD" if prev_commit else "-n 5"
    try:
        if prev_commit:
            r = run_cmd(
                ["git", "log", git_range, "--no-merges", "--pretty=format:%s", "-n", "10"],
                check=False,
            )
        else:
            r = run_cmd(
                ["git", "log", "--no-merges", "--pretty=format:%s", "-n", "5"],
                check=False,
            )
        if r.returncode == 0 and r.stdout.strip():
            for subj in r.stdout.strip().splitlines():
                subj = subj.strip()
                if subj and subj not in lines:
                    lines.append(subj)
    except Exception:
        pass

    return lines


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

    ensure_ota_release(repo)
    components = parse_build_manifest(firmware_dir)

    variants = []
    for fname in sorted(os.listdir(firmware_dir)):
        if fname.endswith("-squashfs-combined-efi.img.gz") or fname.endswith("squashfs-combined-efi.img.gz"):
            variants.append(("efi", fname))
        elif fname.endswith("-squashfs-combined.img.gz") or fname.endswith("squashfs-combined.img.gz"):
            variants.append(("legacy", fname))

    if not variants:
        print(f"WARNING: No squashfs-combined*.img.gz found in {firmware_dir}, skipping OTA manifest publish.")
        return

    with tempfile.TemporaryDirectory() as td:
        for boot_mode, fname in variants:
            target = f"{profile}-{boot_mode}"
            fpath = os.path.join(firmware_dir, fname)
            sha = sha256_file(fpath)
            sig = sign_payload(signing_key, target, kernel, build_ts, sha)
            prev = fetch_prev_manifest(repo, target)
            changelog = build_changelog(prev, kernel, custom_tag, components, repo_commit)

            manifest = {
                "target": target,
                "profile": profile,
                "boot_mode": boot_mode,
                "kernel": kernel,
                "build_ts": build_ts,
                "repo_commit": repo_commit,
                "custom_tag": custom_tag,
                "file_name": fname,
                "url": f"https://github.com/{repo}/releases/download/{release_tag}/{fname}",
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

    print("OTA manifests published successfully.")


if __name__ == "__main__":
    main()

