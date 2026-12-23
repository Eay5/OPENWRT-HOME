# OpenWrt (ImmortalWrt / LEDE) x86_64 自动构建项目

[![ImmortalWrt](https://img.shields.io/badge/Source-ImmortalWrt%20Master-blue.svg)](https://github.com/immortalwrt/immortalwrt)
[![LEDE](https://img.shields.io/badge/Source-coolsnowwolf%2Flede-teal.svg)](https://github.com/coolsnowwolf/lede)
[![Kernel](https://img.shields.io/badge/Kernel-Linux%206.18%20LTS%20%7C%207.3-success.svg)](https://kernel.org/)
[![Package Manager](https://img.shields.io/badge/Package%20Manager-APK%20%7C%20OPKG-orange.svg)](https://openwrt.org/)
[![Firewall](https://img.shields.io/badge/Firewall-Firewall4%20(nftables)-red.svg)](https://openwrt.org/docs/guide-user/firewall/firewall_configuration)

面向 **x86_64 物理主路由与虚拟机旁路由（Unraid / PVE / ESXi）** 的全自动高性能固件构建仓库，同时维护 **ImmortalWrt 6.18 LTS（原生 APK）** 与 **coolsnowwolf/lede 7.3（原生 OPKG）** 两套彻底解耦的独立编译体系。全系基于 **Firewall4 (`nftables`)** 架构，内置专属 **Argon 品牌视觉（独立 Logo / Favicon / 主题色）** 与 **「系统 -> 运行诊断与日志导出」(`openwrt-diag v2.3`)**。

---

## 📌 默认信息与品牌视觉

| 固件角色 | 默认主机名 | 默认后台 IP | 专属主题色 | 核心定位 |
| :--- | :--- | :--- | :--- | :--- |
| **物理主路由** (`physical`) | `EAY-core` | `192.168.1.1` | 科技蓝 `#2563eb` | 全功能物理主路由（多网口自动划 WAN/LAN） |
| **Proxy 旁路由** (`proxy`) | `EAY-proxy` | `192.168.0.233` | 高级紫 `#7c3aed` | 虚拟机透明代理旁路由（HomeProxy + SmartDNS） |
| **Lucky 网关** (`lucky`) | `EAY-lucky` | `192.168.0.245` | 清翠绿 `#16a34a` | 纯净反代 / STUN 穿透专属网关 |
| **HONK 旁路由** (`honk`) | `EAY-honk` | `192.168.0.233` | 科技蓝 `#2563eb` | eBPF 内核态透明代理（HONK + Doona Web UI） |

- **默认账号**：`root` / **无密码**（首次登录直接回车）
- **默认主题**：全系默认 `Argon`（纯居中 Logo、自动替换浏览器标签页 Favicon，LEDE 已剔除旧 Design 主题）
- **包管理器**：ImmortalWrt 系列使用原生 `apk` (`apk-tools` 3.x)；LEDE 系列使用原生 `opkg`
- **诊断工具**：LuCI 菜单 **系统 -> 运行诊断与日志导出**（命令行：`openwrt-diag`，按固件与主机名独立命名导出文件）

---

## 📦 固件版本矩阵

### 1. ImmortalWrt 6.18 LTS 系列（主力推荐 · 原生 `apk`）

| 版本代号 | 目标场景 | 核心特性与组件 |
| :--- | :--- | :--- |
| **`6.18-physical`** | **x86 物理机主路由直装**<br>(`EAY-core`) | **AdGuardHome (`:53`) + Dnsmasq (`:5354`) + HomeProxy (`:5333`) + SmartDNS (`:653`)** 三层解耦 DNS（支持 HomeProxy 开关自动无缝切换 SmartDNS 回退）<br>集成 **SQM CAKE (`diffserv4`) + PCDN 隔离 + 监控 CS4 优先 + Fullcone NAT + Lucky + Docker + MiniUPnPd + 传感器/NVMe SMART 监控**，含 Intel/AMD 微码与全系 2.5G/5G/10G 物理网卡驱动。 |
| **`6.18`** | **虚拟机 / 软路由旁路**<br>(`EAY-proxy`) | **HomeProxy (Sing-box)** + **SmartDNS (`:6053`)** + **Dnsmasq 2.93+**<br>已剔除旁路由无用的 UPnP 与 SmartDNS Web UI，内置全套 VirtIO / VMXNET3 驱动。📖 [Unraid 虚拟机调优指南](UNRAID-VM-GUIDE.md) |
| **`6.18-lucky`** | **反代 / STUN 穿透网关**<br>(`EAY-lucky`) | **Lucky 大吉满血版**（默认 IP `192.168.0.245`）<br>已剔除代理、DDNS、KMS、FTP 等冗余组件，专注 100 万级并发连接、AES-NI 加速与 IPv6 双栈穿透。 |
| **`6.18-honk`** | **eBPF 内核态透明代理**<br>(`EAY-honk`) | **HONK (eBPF + Doona Web UI)** + **SmartDNS (`:6053`)**<br>开启内核 BTF 与 TC eBPF 硬件级挂载分流，极致吞吐与超低延迟。 |

### 2. LEDE 7.3 主线系列（`coolsnowwolf/lede` · 原生 `opkg`）

已全面跟进 `coolsnowwolf/lede` 主线 **Linux 7.3 内核**，与 ImmortalWrt 体系完全隔离、错峰编译，完整同步以上 4 个版本的插件精简、物理机实战配置与品牌视觉：

| 版本代号 | 对应工作流 | 说明 |
| :--- | :--- | :--- |
| **`lede-7.3-physical`** | `Build 7.3 LEDE (x86 Physical 2.5G)` | 对齐 `6.18-physical` 全功能物理主路由（含 `r8125-rss`/`r8126-rss`/`igc`/`ixgbe`/`i40e`、PCDN/CAKE/DNS 联动与 SMART 监控） |
| **`lede-7.3`** | `Build 7.3 LEDE (HomeProxy)` | 对齐 `6.18`（`EAY-proxy`），HomeProxy + SmartDNS + 诊断导出（已精简 UPnP） |
| **`lede-7.3-lucky`** | `Build 7.3 LEDE (LUCKY)` | 对齐 `6.18-lucky`（`EAY-lucky`），独立 `lucky-files/` + 纯净 Lucky 穿透网关 |
| **`lede-7.3-honk`** | `Build 7.3 LEDE (HONK eBPF)` | 对齐 `6.18-honk`（`EAY-honk`），内核 BTF + HONK eBPF + SmartDNS |
| **`lede-7.3-all`** | `Build ALL 7.3 LEDE Firmwares` | 一键并发触发以上全部 4 个 LEDE 7.3 固件构建 |

---

## 🌟 核心特性

1. **物理主路由全栈调优 (`EAY-core`)**：
   - 首启按物理网口数自动划分 `eth0=WAN`、其余加入 `br-lan`；
   - **DNS 三层解耦 + 动态联动**：HomeProxy 开启时独占走 `AdGuardHome (:53) → dnsmasq (:5354) → HomeProxy (:5333) → SmartDNS (:653)`（零泄漏）；HomeProxy 关闭时自动通过 `smartdns-dnsmasq-fallback.sh` 无缝切回 `AdGuardHome (:53) → dnsmasq (:5354) → SmartDNS (:653)`，支持在 LuCI 网页随时开关切换；
   - **PCDN 隔离与防缓冲膨胀**：基于 `nftables` 自动将 PCDN 流量标记为 `CS1 (Bulk)`、监控流量标记为 `CS4 (Video)`，配合 `SQM CAKE` 实现满载上行下日常上网/游戏 `<1ms` 排队延迟。
2. **深度网络与内核调优**：全固件启用 `x86-64-v2` 与 `GOAMD64=v2` 指令集加速；内置 TCP BBR + `fq`、首包窗口加速 (`initcwnd=32`)、BIG TCP、多队列 RSS/XPS 均衡、关闭多队列冗余 `packet_steering`、UDP GRO 硬件卸载与 `GOMEMLIMIT=512MiB` 内存收敛。
3. **0 秒即时续保与 `openwrt-diag v2.3` 诊断**：通过 `/etc/hotplug.d/net/99-tun-daemon-guard` 保障代理重启后 0 秒恢复队列与 OOM (`-900`) 保护；内置 v2.3 全链路诊断工具，自动识别固件角色、导出带固件标识的脱敏报告（含软中断、CAKE 队列、DNS 测速、HomeProxy/Lucky/AdGuardHome 专项日志与 NVMe SMART 健康度）。
4. **高速 CI 编译体系**：剔除耗时 2 小时的 `smartdns-ui` (`rust/host`) 依赖，启用统一共享 `toolchain` 缓存、按配置隔离 2.5G `ccache`、持久化 `GOCACHE` 与按需磁盘清理，Release 标题精确显示内核小版本号（如 `6.18.67` / `7.3.10`）。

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

1. **Fork** 本仓库并进入 **Actions** 页面（默认锁定 `ubuntu-24.04` 黄金构建环境）；
2. 按需选择对应工作流：
   - **ImmortalWrt 6.18**：`Build 6.18 ImmortalWrt` / `Physical` / `HONK` / `LUCKY` / `Build ALL`
   - **LEDE 7.3**：`Build 7.3 LEDE (HomeProxy)` / `Physical` / `HONK` / `LUCKY` / `Build ALL 7.3 LEDE Firmwares`
3. 点击右侧 **Run workflow** 即可全自动编译并发布至 Releases。

---

## ❤️ 致谢

感谢 [ImmortalWrt](https://github.com/immortalwrt/immortalwrt)、[coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)、[Sing-box](https://github.com/SagerNet/sing-box)、[SmartDNS](https://github.com/PikuZheng/smartdns)、[HONK](https://github.com/kenzok8/openwrt-honk)、[Lucky](https://github.com/gdy666/luci-app-lucky)、[Turbo ACC](https://github.com/chenmozhijin/turboacc)、[Argon](https://github.com/jerrykuku/luci-theme-argon) 及所有开源社区贡献者！
