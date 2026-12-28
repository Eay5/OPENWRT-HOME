#!/usr/bin/env python3
"""
EAY-OTA 上游内核与核心组件版本巡检脚本（~15 秒轻量运行，无需完整克隆源码）
- 监控：
  1. Linux 6.18 内核 (immortalwrt/immortalwrt include/kernel-6.18)
  2. Linux 7.3 内核 (coolsnowwolf/lede include/kernel-7.3)
  3. sing-box / AdGuardHome (immortalwrt/packages Makefile PKG_VERSION)
  4. HomeProxy (immortalwrt/homeproxy HEAD)
  5. SmartDNS (PikuZheng/smartdns 最新正式 tag)
  6. Lucky (gdy666/lucky 最新 v* tag)
  7. HONK (kenzok8/openwrt-honk main HEAD)
  8. Argon 主题 (jerrykuku/luci-theme-argon master HEAD)
  9. 物理机网卡驱动 r8125 / r8126 (coolsnowwolf/lede Makefile)
  10. Dockerd (immortalwrt/packages & coolsnowwolf/packages)
  11. firewall4 / dnsmasq (immortalwrt/immortalwrt & coolsnowwolf/lede)
- 状态快照保存在固定 Release `ota-manifests` 的 `upstream-state.json`，零污染 Git 历史。
"""
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.request

MANIFEST_TAG = "ota-manifests"
STATE_ASSET = "upstream-state.json"
# 非内核组件自动触发的防抖冷却时间（秒）：默认 3 小时，避免上游短时间连续推送导致反复重编
COOLDOWN_SECONDS = int(os.environ.get("COOLDOWN_SECONDS", str(3 * 3600)))

ALL_TARGETS = [
    "core_618", "proxy_618", "lucky_618", "honk_618",
    "core_73", "proxy_73", "lucky_73", "honk_73",
]

# 目标标识 -> OTA profile 前缀（用于交叉核对已发布的 latest-<profile>-efi.json）
TARGET_PROFILE_MAP = {
    "core_618":  "eay-core-6.18",
    "proxy_618": "eay-proxy-6.18",
    "lucky_618": "eay-lucky-6.18",
    "honk_618":  "eay-honk-6.18",
    "core_73":   "eay-core-lede-7.3",
    "proxy_73":  "eay-proxy-lede-7.3",
    "lucky_73":  "eay-lucky-lede-7.3",
    "honk_73":   "eay-honk-lede-7.3",
}

# 目标标识 -> 对应独立工作流名称关键词（用于检测手动/全编任务是否正在运行）
TARGET_WORKFLOW_KEYWORDS = {
    "core_618":  ["EAY-core (6.18)", "ALL全编 (6.18)"],
    "proxy_618": ["EAY-proxy (6.18)", "ALL全编 (6.18)"],
    "lucky_618": ["EAY-lucky (6.18)", "ALL全编 (6.18)"],
    "honk_618":  ["EAY-honk (6.18)", "ALL全编 (6.18)"],
    "core_73":   ["EAY-core (LEDE 7.3)", "ALL全编 (LEDE 7.3)"],
    "proxy_73":  ["EAY-proxy (LEDE 7.3)", "ALL全编 (LEDE 7.3)"],
    "lucky_73":  ["EAY-lucky (LEDE 7.3)", "ALL全编 (LEDE 7.3)"],
    "honk_73":   ["EAY-honk (LEDE 7.3)", "ALL全编 (LEDE 7.3)"],
}

# 监控项中文名称映射（用于巡检日志与更新摘要）
ITEM_LABELS = {
    "kernel_618":   "ImmortalWrt Linux 6.18 内核",
    "kernel_73":    "LEDE Linux 7.3 内核",
    "openwrt_618":  "ImmortalWrt 系统版本",
    "openwrt_73":   "LEDE OpenWrt 系统版本",
    "sing_box":     "Sing-box 代理核心",
    "adguardhome":  "AdGuardHome 广告过滤与 DNS",
    "homeproxy":    "HomeProxy 代理管理界面",
    "smartdns":     "SmartDNS 智能分流解析",
    "lucky":        "Lucky 内网穿透与反代",
    "honk":         "HONK (eBPF) 透明代理",
    "argon":        "Argon 主题界面",
    "dockerd_618":  "Docker 容器引擎 (6.18)",
    "dockerd_73":   "Docker 容器引擎 (LEDE 7.3)",
    "r8125_73":     "Realtek r8125 2.5G 网卡驱动",
    "r8126_73":     "Realtek r8126 5G 网卡驱动",
    "fw4_618":      "Firewall4 防火墙 (6.18)",
    "dnsmasq_618":  "Dnsmasq DNS 服务 (6.18)",
    "fw4_73":       "Firewall4 防火墙 (LEDE 7.3)",
    "dnsmasq_73":   "Dnsmasq DNS 服务 (LEDE 7.3)",
}

# 每个监控项变更后定向触发的固件集合
IMPACT_MAP = {
    "kernel_618":   ["core_618", "proxy_618", "lucky_618", "honk_618"],
    "kernel_73":    ["core_73", "proxy_73", "lucky_73", "honk_73"],
    "openwrt_618":  ["core_618", "proxy_618", "lucky_618", "honk_618"],
    "openwrt_73":   ["core_73", "proxy_73", "lucky_73", "honk_73"],
    "sing_box":     ["core_618", "proxy_618", "core_73", "proxy_73"],
    "adguardhome":  ["core_618", "proxy_618", "core_73", "proxy_73"],
    "homeproxy":    ["core_618", "proxy_618", "core_73", "proxy_73"],
    "smartdns":     ["core_618", "proxy_618", "honk_618", "core_73", "proxy_73", "honk_73"],
    "lucky":        ["core_618", "lucky_618", "core_73", "lucky_73"],
    "honk":         ["honk_618", "honk_73"],
    "argon":        ALL_TARGETS,
    "dockerd_618":  ["core_618"],
    "dockerd_73":   ["core_73"],
    "r8125_73":     ["core_73"],
    "r8126_73":     ["core_73"],
    "fw4_618":      ["core_618", "proxy_618", "lucky_618", "honk_618"],
    "dnsmasq_618":  ["core_618", "proxy_618", "lucky_618", "honk_618"],
    "fw4_73":       ["core_73", "proxy_73", "lucky_73", "honk_73"],
    "dnsmasq_73":   ["core_73", "proxy_73", "lucky_73", "honk_73"],
}


def fetch_raw(url, timeout=15, retries=3):
    last_err = None
    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "eay-ota-watch"})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read().decode("utf-8", errors="ignore")
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return ""
            last_err = e
        except Exception as e:
            last_err = e
        if attempt < retries:
            time.sleep(attempt)
    print(f"  [warn] fetch failed {url}: {last_err}", file=sys.stderr)
    return ""


def parse_makefile_ver(url, var="PKG_VERSION"):
    text = fetch_raw(url)
    if not text:
        return ""
    m = re.search(rf"^{re.escape(var)}\s*[:?]?=\s*([^\s#]+)", text, re.MULTILINE)
    return m.group(1).strip() if m else ""


def parse_kernel_ver(urls, series):
    if isinstance(urls, str):
        urls = [urls]
    for url in urls:
        text = fetch_raw(url)
        if not text:
            continue
        m = re.search(rf"^LINUX_VERSION-{re.escape(series)}\s*[:?]?=\s*([^\s#]*)", text, re.MULTILINE)
        if not m:
            continue
        val = m.group(1).strip()
        if not val:
            return series
        if val.startswith("."):
            return f"{series}{val}"
        return val
    return ""


def parse_openwrt_ver(url):
    text = fetch_raw(url)
    if not text:
        return ""
    m = re.search(r"^VERSION_NUMBER:=\$\(if \$\(VERSION_NUMBER\),\$\(VERSION_NUMBER\),([^)]+)\)", text, re.MULTILINE)
    return m.group(1).strip().rstrip("-") if m else ""


def git_ls_head(repo_url, ref="HEAD"):
    try:
        r = subprocess.run(
            ["git", "ls-remote", repo_url, ref],
            capture_output=True, text=True, timeout=20, check=False
        )
        if r.returncode == 0 and r.stdout.strip():
            return r.stdout.strip().splitlines()[0].split()[0][:12]
    except Exception as e:
        print(f"  [warn] git ls-remote failed {repo_url}: {e}", file=sys.stderr)
    return ""


def git_latest_tag(repo_url, pattern, exclude=None):
    try:
        r = subprocess.run(
            ["git", "ls-remote", "--tags", "--refs", repo_url],
            capture_output=True, text=True, timeout=20, check=False
        )
        if r.returncode != 0:
            return ""
        tags = []
        for line in r.stdout.splitlines():
            parts = line.split()
            if len(parts) < 2:
                continue
            ref = parts[1].replace("refs/tags/", "")
            if exclude and exclude in ref:
                continue
            if re.match(pattern, ref):
                tags.append(ref)
        if not tags:
            return ""

        def sort_key(t):
            return [int(x) if x.isdigit() else x for x in re.split(r"([0-9]+)", t)]

        tags.sort(key=sort_key)
        return tags[-1]
    except Exception as e:
        print(f"  [warn] git tag scan failed {repo_url}: {e}", file=sys.stderr)
        return ""


def collect_current_state():
    print("=== 正在并发巡检上游内核与核心组件版本 ===")
    tasks = {
        "kernel_618":  lambda: parse_kernel_ver([
            "https://raw.githubusercontent.com/immortalwrt/immortalwrt/master/target/linux/generic/kernel-6.18",
            "https://raw.githubusercontent.com/immortalwrt/immortalwrt/master/include/kernel-6.18",
        ], "6.18"),
        "kernel_73":   lambda: parse_kernel_ver([
            "https://raw.githubusercontent.com/coolsnowwolf/lede/master/include/kernel-7.3",
            "https://raw.githubusercontent.com/coolsnowwolf/lede/master/target/linux/generic/kernel-7.3",
        ], "7.3"),
        "openwrt_618": lambda: parse_openwrt_ver("https://raw.githubusercontent.com/immortalwrt/immortalwrt/master/include/version.mk"),
        "openwrt_73":  lambda: parse_openwrt_ver("https://raw.githubusercontent.com/coolsnowwolf/lede/master/include/version.mk"),
        "sing_box":    lambda: parse_makefile_ver("https://raw.githubusercontent.com/immortalwrt/packages/master/net/sing-box/Makefile"),
        "adguardhome": lambda: parse_makefile_ver("https://raw.githubusercontent.com/immortalwrt/packages/master/net/adguardhome/Makefile"),
        "homeproxy":   lambda: git_ls_head("https://github.com/immortalwrt/homeproxy.git", "refs/heads/master"),
        "smartdns":    lambda: git_latest_tag("https://github.com/PikuZheng/smartdns.git", r"^1\.[0-9]+\.v[0-9.]+$", exclude="canary"),
        "lucky":       lambda: git_latest_tag("https://github.com/gdy666/lucky.git", r"^v[0-9.]+$"),
        "honk":        lambda: git_ls_head("https://github.com/kenzok8/openwrt-honk.git", "refs/heads/main"),
        "argon":       lambda: git_ls_head("https://github.com/jerrykuku/luci-theme-argon.git", "refs/heads/master"),
        "dockerd_618": lambda: parse_makefile_ver("https://raw.githubusercontent.com/immortalwrt/packages/master/utils/dockerd/Makefile"),
        "dockerd_73":  lambda: parse_makefile_ver("https://raw.githubusercontent.com/coolsnowwolf/packages/master/utils/dockerd/Makefile"),
        "r8125_73":    lambda: parse_makefile_ver("https://raw.githubusercontent.com/coolsnowwolf/lede/master/package/kernel/r8125/Makefile"),
        "r8126_73":    lambda: parse_makefile_ver("https://raw.githubusercontent.com/coolsnowwolf/lede/master/package/kernel/r8126/Makefile"),
        "fw4_618":     lambda: parse_makefile_ver("https://raw.githubusercontent.com/immortalwrt/immortalwrt/master/package/network/config/firewall4/Makefile", "PKG_SOURCE_DATE"),
        "dnsmasq_618": lambda: parse_makefile_ver("https://raw.githubusercontent.com/immortalwrt/immortalwrt/master/package/network/services/dnsmasq/Makefile", "PKG_UPSTREAM_VERSION"),
        "fw4_73":      lambda: parse_makefile_ver("https://raw.githubusercontent.com/coolsnowwolf/lede/master/package/network/config/firewall4/Makefile", "PKG_SOURCE_DATE"),
        "dnsmasq_73":  lambda: parse_makefile_ver("https://raw.githubusercontent.com/coolsnowwolf/lede/master/package/network/services/dnsmasq/Makefile", "PKG_UPSTREAM_VERSION"),
    }
    state = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        future_map = {pool.submit(fn): key for key, fn in tasks.items()}
        for fut in concurrent.futures.as_completed(future_map):
            key = future_map[fut]
            try:
                state[key] = fut.result()
            except Exception as e:
                print(f"  [warn] check {key} error: {e}", file=sys.stderr)
                state[key] = ""
    # 按原始顺序打印
    ordered = {}
    for k in tasks:
        ordered[k] = state.get(k, "")
        print(f"  {k:12s} = {ordered[k] or '(fetch failed)'}")
    return ordered


def ensure_ota_release(repo):
    r = subprocess.run(["gh", "release", "view", MANIFEST_TAG, "--repo", repo], capture_output=True, text=True)
    if r.returncode == 0:
        return
    subprocess.run(
        [
            "gh", "release", "create", MANIFEST_TAG, "--repo", repo,
            "--title", "🔐 EAY-OTA 签名更新清单频道 (自动维护 · 勿删)",
            "--notes", "本 Release 存放各固件 OTA 签名清单与上游巡检状态快照，请勿删除。",
        ],
        check=True,
    )


def load_prev_state(repo):
    url = f"https://github.com/{repo}/releases/download/{MANIFEST_TAG}/{STATE_ASSET}"
    raw = fetch_raw(url, timeout=15)
    if not raw:
        return None
    try:
        return json.loads(raw)
    except Exception:
        return None


def save_state(repo, state):
    ensure_ota_release(repo)
    with tempfile.TemporaryDirectory() as td:
        fp = os.path.join(td, STATE_ASSET)
        with open(fp, "w", encoding="utf-8", newline="\n") as f:
            json.dump(state, f, ensure_ascii=False, indent=2)
            f.write("\n")
        subprocess.run(
            ["gh", "release", "upload", MANIFEST_TAG, fp, "--repo", repo, "--clobber"],
            check=True,
        )


def write_output(key, value):
    out_file = os.environ.get("GITHUB_OUTPUT")
    if out_file:
        with open(out_file, "a", encoding="utf-8") as f:
            f.write(f"{key}={value}\n")
    print(f"OUTPUT: {key}={value}")


def is_valid_value(key, val):
    """过滤 GitHub 502/HTML 异常页面或未展开的 Makefile 宏，避免误判为版本变更"""
    if not val or "<" in val or ">" in val or "$(" in val or len(val) > 64:
        return False
    if key == "kernel_618":
        return bool(re.match(r"^6\.18(\.[0-9]+)?$", val))
    if key == "kernel_73":
        return bool(re.match(r"^7\.3(\.[0-9]+)?$", val))
    if key in ("openwrt_618", "openwrt_73"):
        return val == "SNAPSHOT" or bool(re.match(r"^[0-9]+\.[0-9]+(\.[0-9]+)?$", val))
    if key in ("homeproxy", "honk", "argon"):
        return bool(re.match(r"^[0-9a-f]{7,40}$", val))
    return True


def get_active_workflow_names(repo):
    """查询当前正在运行或排队中的工作流名称，避免与手动编译/全编重复撞车"""
    names = []
    cur_run_id = str(os.environ.get("GITHUB_RUN_ID", ""))
    for status in ("in_progress", "queued"):
        try:
            r = subprocess.run(
                ["gh", "api", f"repos/{repo}/actions/runs?status={status}&per_page=30"],
                capture_output=True, text=True, timeout=15, check=False,
            )
            if r.returncode != 0 or not r.stdout.strip():
                continue
            data = json.loads(r.stdout)
            for run in data.get("workflow_runs", []):
                rid = str(run.get("id", ""))
                if rid == cur_run_id:
                    continue
                nm = run.get("name", "")
                if nm:
                    names.append(nm)
                if "智能巡检" in nm and rid:
                    try:
                        jr = subprocess.run(
                            ["gh", "api", f"repos/{repo}/actions/runs/{rid}/jobs?per_page=30"],
                            capture_output=True, text=True, timeout=15, check=False,
                        )
                        if jr.returncode == 0 and jr.stdout.strip():
                            for job in json.loads(jr.stdout).get("jobs", []):
                                if job.get("status") in ("in_progress", "queued") and job.get("name"):
                                    names.append(job["name"])
                    except Exception:
                        pass
        except Exception:
            pass
    return names


def fetch_published_kernel(repo, target):
    """读取该目标已发布到 ota-manifests 的最新内核版本，避免重复编同一内核"""
    profile = TARGET_PROFILE_MAP.get(target, "")
    if not profile:
        return ""
    url = f"https://github.com/{repo}/releases/download/{MANIFEST_TAG}/latest-{profile}-efi.json"
    raw = fetch_raw(url, timeout=10)
    if not raw:
        return ""
    try:
        return str(json.loads(raw).get("kernel", "")).strip()
    except Exception:
        return ""


def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    force_all = os.environ.get("FORCE_ALL", "false").lower() == "true"
    dry_run = os.environ.get("DRY_RUN", "false").lower() == "true"
    now_ts = int(time.time())

    raw_curr = collect_current_state()
    curr = {k: (v if is_valid_value(k, v) else "") for k, v in raw_curr.items()}
    prev = load_prev_state(repo)

    prev_meta = (prev or {}).get("_meta", {}) if isinstance(prev, dict) else {}
    last_trig_map = dict(prev_meta.get("last_triggered", {}))

    # 合并状态：仅用通过合法性校验的值覆盖
    merged = {k: v for k, v in (prev or {}).items() if not k.startswith("_")}
    for k, v in curr.items():
        if v:
            merged[k] = v

    candidate_reasons = {t: [] for t in ALL_TARGETS}
    kernel_changed_targets = set()
    changed_items = []
    changed_keys = []

    if prev is None:
        print("首次运行巡检：已建立基准快照 (upstream-state.json)。")
        if force_all:
            for t in ALL_TARGETS:
                candidate_reasons[t].append("手动强制触发全 8 版基线构建")
            changed_items.append("手动强制触发全 8 版基线构建")
    else:
        for k, new_v in curr.items():
            old_v = prev.get(k, "")
            if new_v and old_v and is_valid_value(k, old_v) and new_v != old_v:
                label = ITEM_LABELS.get(k, k)
                desc = f"{label}：{old_v} → {new_v}"
                changed_items.append(desc)
                changed_keys.append(k)
                for t in IMPACT_MAP.get(k, []):
                    candidate_reasons[t].append(desc)
                    if k in ("kernel_618", "kernel_73", "openwrt_618", "openwrt_73"):
                        kernel_changed_targets.add(t)
        if force_all:
            for t in ALL_TARGETS:
                candidate_reasons[t].append("手动强制触发全 8 版构建")
            changed_items.append("手动强制触发全 8 版构建")

    # ==================== 多重防重复编译过滤 ====================
    active_wfs = get_active_workflow_names(repo) if any(candidate_reasons.values()) else []
    if active_wfs:
        print(f"当前运行/排队中的其他工作流: {active_wfs}")

    triggered = set()
    deferred_targets = set()
    target_decisions = {}

    for t in ALL_TARGETS:
        reasons = candidate_reasons[t]
        if not reasons:
            target_decisions[t] = ("— 无变化", "")
            continue
        if force_all:
            triggered.add(t)
            target_decisions[t] = ("🚀 强制触发", "；".join(reasons))
            continue

        # 保护 1：若对应的独立工作流或全编工作流正在运行/排队，跳过本次避免撞车
        kws = TARGET_WORKFLOW_KEYWORDS.get(t, [])
        if any(any(kw in wf for kw in kws) for wf in active_wfs):
            print(f"  [防重跳过] {t}: 检测到对应编译任务已在运行/排队中，延后至下次巡检")
            deferred_targets.add(t)
            target_decisions[t] = ("🛡️ 防撞车延后", "对应编译任务正在运行/排队中")
            continue

        # 保护 2：若仅因内核变更触发，但 ota-manifests 里已发布该内核版本（如刚手动编过），跳过
        is_kernel_only = (t in kernel_changed_targets) and all("内核" in r for r in reasons)
        if is_kernel_only:
            want_k = curr.get("kernel_618") if t.endswith("_618") else curr.get("kernel_73")
            pub_k = fetch_published_kernel(repo, t)
            if want_k and pub_k == want_k:
                print(f"  [防重跳过] {t}: ota-manifests 已包含最新内核 Linux {pub_k}，无需重复编译")
                target_decisions[t] = ("🛡️ 已发布跳过", f"OTA 频道已是最新内核 {pub_k}")
                continue

        # 保护 3：非内核组件更新的冷却防抖（默认 3 小时内不重复自动触发同一固件；内核升级不受冷却限制）
        if t not in kernel_changed_targets:
            last_t = int(last_trig_map.get(t, 0) or 0)
            elapsed = now_ts - last_t
            if last_t > 0 and elapsed < COOLDOWN_SECONDS:
                remain_min = max(1, (COOLDOWN_SECONDS - elapsed) // 60)
                print(f"  [冷却防抖] {t}: 距上次自动编译仅 {elapsed // 60} 分钟，剩余冷却 {remain_min} 分钟（延后合并编译）")
                deferred_targets.add(t)
                target_decisions[t] = ("⏳ 冷却延后", f"距上次自动编译 {elapsed // 60} 分钟，剩余冷却 {remain_min} 分钟")
                continue

        triggered.add(t)
        target_decisions[t] = ("🚀 触发编译", "；".join(reasons))

    # 若某个变更项有受影响目标被延后（运行中或冷却中），则暂不推进该变更项的快照版本，确保延后结束后自动补编
    if prev is not None and deferred_targets:
        for k in changed_keys:
            if any(t in deferred_targets for t in IMPACT_MAP.get(k, [])):
                merged[k] = prev.get(k, merged.get(k, ""))

    for t in triggered:
        last_trig_map[t] = now_ts
    merged["_meta"] = {
        "updated_at": now_ts,
        "last_triggered": last_trig_map,
    }

    if changed_items:
        print("=== 检测到上游更新 ===")
        for item in changed_items:
            print(f"  * {item}")
        if triggered:
            print(f"=== 本次放行触发编译 ({len(triggered)} 个): {', '.join(sorted(triggered))} ===")
        else:
            print("=== 所有候选目标均已触发防重复/冷却保护，本次不启动新编译 ===")
    else:
        print("=== 上游内核与核心组件均无变化，跳过本次编译 ===")

    if not dry_run and (prev is None or triggered or (changed_items and not deferred_targets) or any(merged.get(k) != (prev or {}).get(k) for k in curr)):
        save_state(repo, merged)
        print("已更新 ota-manifests/upstream-state.json。")

    if dry_run:
        print("DRY_RUN=true：不触发编译任务。")
        triggered.clear()

    for t in ALL_TARGETS:
        write_output(t, "true" if t in triggered else "false")

    # 生成简短可读的自动构建标签（Tag 需保持 ASCII 安全字符，中文说明在 OTA 更新日志中展开）
    auto_tag = ""
    if any("内核" in c for c in changed_items):
        auto_tag = "auto-kernel"
    elif any("手动强制" in c for c in changed_items):
        auto_tag = "ota-init"
    elif changed_items:
        auto_tag = "auto-update"
    write_output("auto_tag", auto_tag)
    write_output("summary", "；".join(changed_items) if changed_items else "上游无更新")

    # 写入 GitHub Actions Job Summary 可视化中文巡检面板
    summary_file = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_file:
        try:
            with open(summary_file, "a", encoding="utf-8") as sf:
                sf.write("## 🔍 上游内核与核心组件巡检报告\n\n")
                if dry_run:
                    sf.write("> ⚠️ **演练模式 (`dry_run=true`)**：仅展示巡检结果，不实际触发编译。\n\n")
                sf.write("### 1. 监控项版本对比\n")
                sf.write("| 监控项 | 上次快照 | 本次检测 | 状态 |\n")
                sf.write("| :--- | :--- | :--- | :--- |\n")
                for k, label in ITEM_LABELS.items():
                    old_v = (prev or {}).get(k, "-") or "-"
                    new_v = curr.get(k, "") or ""
                    if not new_v:
                        st = "⚠️ 拉取失败（保留旧值）"
                        new_disp = "-"
                    elif prev is None:
                        st = "📌 基准初始化"
                        new_disp = f"`{new_v}`"
                    elif old_v != "-" and new_v != old_v:
                        st = "🆕 **有更新**"
                        new_disp = f"`{new_v}`"
                    else:
                        st = "✅ 无变化"
                        new_disp = f"`{new_v}`"
                    old_disp = f"`{old_v}`" if old_v != "-" else "-"
                    sf.write(f"| {label} | {old_disp} | {new_disp} | {st} |\n")
                sf.write("\n### 2. 各固件触发决策\n")
                sf.write("| 固件目标 | 决策 | 说明 |\n")
                sf.write("| :--- | :--- | :--- |\n")
                for t in ALL_TARGETS:
                    st, reason = target_decisions.get(t, ("— 无变化", ""))
                    if dry_run and st.startswith("🚀"):
                        st = "🧪 演练跳过"
                    sf.write(f"| `{TARGET_PROFILE_MAP.get(t, t)}` | {st} | {reason or '-'} |\n")
        except Exception as e:
            print(f"  [warn] failed to write step summary: {e}", file=sys.stderr)


if __name__ == "__main__":
    main()

