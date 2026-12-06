# Clash Verge Rev 推荐基础设置清单

以下参数对应 `~/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/verge.yaml` 与 `config.yaml`，建议通过 GUI 或 `scripts/net-mode.sh` 统一维护。

## 1. 核心开关对照表

| 设置项 | 推荐值 | 原因与避坑说明 |
|---|---|---|
| 混合端口 (`verge_mixed_port`) | `7897` | 供 AI 硬绑启动器、终端 `cc`/`cx`、`ai-killswitch`、`clash-watchdog` 统一探测 |
| 代理模式 (`mode`) | **`rule`** | 永远不要将 `global` 当默认模式；尤其警惕 `mode=global` 且 `GLOBAL=DIRECT`（等效裸连） |
| TUN 模式 (`enable_tun_mode`) | 日常/共存 `true`；单位全隧道抢路由时 `false` | 开 TUN 覆盖不走系统代理的桌面端（如 IDE/Signal）；冲突时一键 `netmode work` 切回纯显式代理 |
| TUN 协议栈 (`tun.stack`) | **`mixed`** | **必须在 GUI「设置 → TUN 模式 → 协议栈」或 `config.yaml` 中确认**，因为 Clash Verge 会在脚本之后覆盖 `tun` 块 |
| 系统代理 (`enable_system_proxy`) | `true` | 配合系统代理绕过列表，让普通浏览器访问内网与国内站不进代理 |
| 系统代理守卫 (`enable_proxy_guard`) | `true` | 防止其他客户端意外改写系统代理设置 |
| DNS 覆写 (`enable_dns_settings`) | **`false`** | **关键！** 防止 Clash Verge 默认 `dns_config.yaml` 清空订阅内自带的 AI `nameserver-policy` 与 `respect-rules: true` |
| IPv6 (`ipv6` / `dns.ipv6`) | **`false`** | 避免双栈网络下 IPv6 流量绕过代理直连逃逸 |
| 自动断开旧连接 (`auto_close_connection`) | `true` | 切换节点或策略时立即切断旧 TCP 连接，避免 AI 会话残留旧出口 |

## 2. 彻底解决「DNS 覆写 vs 系统 DNS」打架的标准做法

很多人在 macOS 上容易陷入死循环：关闭 `enable_dns_settings` 担心 `127.0.0.1:53` 不监听；开启 `enable_dns_settings` 又把订阅里精细的 AI DoH 策略覆盖清空；手动把 Wi-Fi DNS 写死 `127.0.0.1` 则在退出 Clash 后整机断网；写死 `114.114.114.114` 又会削弱 Fake-IP 防污染。

推荐统一收敛为以下三步：

1. **`verge.yaml` 保持 `enable_dns_settings: false`**，保留订阅原生的 `respect-rules: true` 与海外 DoH `nameserver-policy`；
2. **在全局 `Script.js` 中显式声明**：
   - `dns.enable = true`
   - `dns.listen = "127.0.0.1:53"`（收紧到 loopback，不暴露 `0.0.0.0:53`）
   - `tun["dns-hijack"] = ["any:53", "tcp://any:53"]`
3. **macOS Wi-Fi DNS 保持自动 DHCP（清空手工残留 DNS）**，同时关闭 Wi-Fi 公网 IPv6：
   ```bash
   sudo networksetup -setdnsservers "Wi-Fi" Empty
   sudo networksetup -setv6linklocal "Wi-Fi"
   ```
   - 开 TUN 时：所有 UDP/TCP 53 请求均被 `dns-hijack` 100% 透明劫持进 Mihomo DNS 引擎；
   - 关 TUN 或退出 Clash 时：系统立刻无缝恢复路由器 DHCP DNS，不会整机断网。

## 3. 版本升级后的必检项

每次升级 Clash Verge Rev 后，建议第一时间运行 `netmode audit`，确认以下三项未被重置：
- `mode` 仍是 `rule`
- `tun.stack` 仍是 `mixed`
- `dns.fake-ip-range` 仍是 `198.19.0.1/16` 且 `dns.respect-rules` 为 `true`
