# OpenWrt (ImmortalWrt / LEDE) x86_64 自动构建项目

[![ImmortalWrt](https://img.shields.io/badge/Source-ImmortalWrt%20Master-blue.svg)](https://github.com/immortalwrt/immortalwrt)
[![LEDE](https://img.shields.io/badge/Source-coolsnowwolf%2Flede-teal.svg)](https://github.com/coolsnowwolf/lede)
[![Kernel](https://img.shields.io/badge/Kernel-Linux%206.18%20LTS%20%7C%207.3-success.svg)](https://kernel.org/)
[![Package Manager](https://img.shields.io/badge/Package%20Manager-APK%20%7C%20OPKG-orange.svg)](https://openwrt.org/)
[![Firewall](https://img.shields.io/badge/Firewall-Firewall4%20(nftables)-red.svg)](https://openwrt.org/docs/guide-user/firewall/firewall_configuration)

面向 **x86_64 虚拟机（Unraid / PVE / ESXi）与物理机软路由** 的全自动高性能固件构建仓库，同时维护 **ImmortalWrt（原生 APK）** 与 **coolsnowwolf/lede（原生 OPKG）** 两套彻底解耦的独立编译体系，全系基于 **Firewall4 (`nftables`)** 架构并内置 **「系统 -> 运行诊断与日志导出」**。

---

## 📌 默认信息

| 属性 | 默认值 |
| :--- | :--- |
| **后台地址** | `192.168.0.233`（`LUCKY` 专属版为 `192.168.0.245`） |
| **默认主机名** | `EAY-core`（物理机）、`EAY-proxy`（HomeProxy）、`EAY-lucky`（Lucky）、`EAY-honk`（Honk） |
| **用户名 / 密码** | `root` / **无密码**（首次登录直接回车） |
| **默认主题** | `Argon`（原生集成主题设置） |
| **包管理器** | ImmortalWrt 系列：`apk` (`apk-tools` 3.x) · LEDE 系列：原生 `opkg` |
| **诊断工具** | LuCI 菜单 **系统 -> 运行诊断与日志导出**（命令行：`openwrt-diag`） |

---

## 📦 固件版本矩阵

### 1. ImmortalWrt 6.18 LTS 系列（主力推荐 · 原生 `apk`）

| 版本代号 | 目标场景 | 核心特性与组件 |
| :--- | :--- | :--- |
| **`6.18`** | **虚拟机 / 软路由**<br>(Unraid / PVE / ESXi) | **HomeProxy (Sing-box)** + **SmartDNS (6053)** + **Dnsmasq 2.93+**<br>全套 VirtIO / VMXNET3 及主流 2.5G/5G/10G 网卡驱动。📖 [Unraid 虚拟机调优指南](UNRAID-VM-GUIDE.md) |
| **`6.18-physical`** | **x86 物理机 / 工控机直装** | **HomeProxy (Sing-box)** + **SmartDNS (6053)**<br>含 Intel/AMD 双微码、全系 2.5G/5G/万兆物理网卡驱动、传感器与硬盘 SMART 监控、多网口自动划分 WAN/LAN。 |
| **`6.18-honk`** | **eBPF 内核态透明代理** | **HONK (eBPF + Doona Web UI)** + **SmartDNS (6053)**<br>开启内核 BTF 与 TC eBPF 硬件级挂载分流，极致吞吐与超低延迟。 |
| **`6.18-lucky`** | **反代 / STUN 穿透专属网关** | **Lucky 大吉满血版**（默认 IP `192.168.0.245`）<br>剔除代理与多余组件，支持 100 万级并发连接、AES-NI 加速与 IPv6 双栈穿透。 |

### 2. LEDE 6.18 LTS 复刻系列（`coolsnowwolf/lede` · 原生 `opkg`）

严格遵循 `coolsnowwolf/lede` 官方 README 依赖与构建流程，与 ImmortalWrt 体系完全隔离、错峰定时编译，完整复刻上方 4 个版本的插件配置与调优脚本：

| 版本代号 | 对应工作流 | 说明 |
| :--- | :--- | :--- |
| **`lede-6.18`** | `Build 6.18 LEDE (HomeProxy)` | 复刻 ImmortalWrt `6.18`，HomeProxy + SmartDNS + 运行诊断导出 |
| **`lede-6.18-physical`** | `Build 6.18 LEDE (x86 Physical 2.5G)` | 复刻 `6.18-physical`，含 LEDE 原生 `r8125-rss`/`r8126-rss`/`igc`/`ixgbe`/`i40e` |
| **`lede-6.18-honk`** | `Build 6.18 LEDE (HONK eBPF)` | 复刻 `6.18-honk`，内核 BTF + HONK eBPF + SmartDNS |
| **`lede-6.18-lucky`** | `Build 6.18 LEDE (LUCKY)` | 复刻 `6.18-lucky`，独立 `lucky-files/` + Lucky 内网穿透 + 诊断导出 |
| **`lede-6.18-all`** | `Build ALL 6.18 LEDE Firmwares` | 一键并发触发以上全部 4 个 LEDE 6.18 固件构建 |

### 3. LEDE Linux 7.3 实验系列（独立尝鲜 · 原生 `opkg`）

| 版本代号 | 对应工作流 | 说明 |
| :--- | :--- | :--- |
| **`7.3-lede`** | `Build 7.3 LEDE (Experimental)` | 通过 LEDE 官方 `CONFIG_TESTING_KERNEL=y` 启用 **Linux 7.3 测试内核**，集成 **HomeProxy + SmartDNS + Turbo ACC (fw4/nftables) + 运行诊断与日志导出**，仅手动触发编译。 |

---

## 🌟 核心特性

1. **主路由 / 旁路由双栖自适应**：自动识别单/多网口与 WAN 拓扑；单臂旁路由模式下自动关闭 DHCP 与 `miniupnpd`（消除私网 UPnP 报错与超时刷屏）、开启 LAN 伪装与 MSS 钳制；主路由模式自动开启软件流卸载、网桥二层直通与全端口 UPnP。
2. **极速 DNS 与透明分流**：SmartDNS (6053) 精简为 8 个国内大厂高速上游（阿里/腾讯/火山）并开启 26 万条内存乐观缓存，实测解析 0ms 响应；精准拦截海外代理 QUIC 并完整保留国内 HTTP/3 加速。
3. **深度网络与内核调优**：全固件启用 `x86-64-v2` 与 `GOAMD64=v2` 指令集加速；内置 TCP BBR + `fq`、首包窗口加速 (`initcwnd=32`)、BIG TCP、VirtIO 多队列 RSS/XPS 均衡与 UDP GRO 硬件卸载。
4. **0 秒即时续保与一键诊断**：通过 `/etc/hotplug.d/net/99-tun-daemon-guard` + 定时守护，在 HomeProxy/HONK 重载后 0 秒补齐 `singtun0`/`dae0` 队列（4096）、多核 RPS 与进程 OOM (`-900`) 保护；后台内置 **「系统 -> 运行诊断与日志导出」** 一键生成脱敏全链路诊断报告。
5. **全组件实时追踪上游 & 编译加速**：自动追踪 Sing-box、HomeProxy、HONK、SmartDNS、Lucky、Argon 最新正式版，并通过 `dl` / `toolchain` / `ccache` 多级缓存大幅缩短 GitHub Actions 编译耗时，Release 标题精确显示实际编译内核小版本号（如 `6.18.66` / `7.3.7`）。

---

## 💡 常用包管理命令对照

| 操作 | ImmortalWrt (`apk`) | LEDE (`opkg`) |
| :--- | :--- | :--- |
| 更新软件源索引 | `apk update` | `opkg update` |
| 搜索软件包 | `apk search <keyword>` | `opkg find <keyword>` |
| 在线安装软件包 | `apk add <pkg>` | `opkg install <pkg>` |
| 安装本地包 | `apk add --allow-untrusted /tmp/xxx.apk` | `opkg install /tmp/xxx.ipk` |
| 卸载软件包 | `apk del <pkg>` | `opkg remove <pkg>` |
| 查看已安装包 | `apk list -I` | `opkg list-installed` |

---

## 🚀 编译指引

1. **Fork** 本仓库并进入 **Actions** 页面；
2. 按需选择对应工作流：
   - **ImmortalWrt 6.18**：`Build 6.18 ImmortalWrt` / `Physical` / `HONK` / `LUCKY` / `Build ALL`
   - **LEDE 6.18**：`Build 6.18 LEDE (HomeProxy)` / `Physical` / `HONK` / `LUCKY` / `Build ALL 6.18 LEDE Firmwares`
   - **LEDE 7.3 实验版**：`Build 7.3 LEDE (Experimental)`
3. 点击右侧 **Run workflow** 即可全自动编译并发布至 Releases。

---

## ❤️ 致谢

感谢 [ImmortalWrt](https://github.com/immortalwrt/immortalwrt)、[coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)、[Sing-box](https://github.com/SagerNet/sing-box)、[SmartDNS](https://github.com/PikuZheng/smartdns)、[HONK](https://github.com/kenzok8/openwrt-honk)、[Lucky](https://github.com/gdy666/luci-app-lucky)、[Turbo ACC](https://github.com/chenmozhijin/turboacc)、[Argon](https://github.com/jerrykuku/luci-theme-argon) 及所有开源社区贡献者！
