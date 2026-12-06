# macOS Proxy Isolation Kit

> **一套面向 macOS 重度开发者与 AI 用户的四域网络隔离、防泄露与自动化自愈配置套件。**
>
> 专门解决「单台 Mac 同时使用 **AI 独享洁净出口（Claude / ChatGPT / Gemini / Codex / IDE）+ 企业零信任 VPN（如 aTrust）+ 跨国远程控制 + Tailscale / ZeroTier 内网穿透 + 移动热点/休眠切网**」时的路由打架、DNS 泄露、AI 裸连封号与企业 NDR 告警痛点。

---

## 为什么做这套方案？（实战沉淀的 7 条工程铁律）

在多网环境下，“把代理连上”很容易，但做到**四类流量各走各的路、出事 1 分钟定位、休眠切网无感自愈、绝不触发企业告警或 AI 账号风控**，核心靠以下 7 条实战经验：

| 常见踩坑痛点 | 沉淀出的工程铁律 |
|---|---|
| 机场中转架构导致 `ipleak`/`dnsleaktest` 持续暴露国内机房 DNS，客户端改 DoH 无解；部分商业“静态住宅 IP”实为卫星/机房 ASN | **铁律 1（出口极简）**：主力坚持**自建独享 CN2 GIA VPS**（DNS 完全自控、IP 纯净）；机场退居**纯应急过渡位**（过渡期绝不打开 AI 服务） |
| 在生产业务服务器上合租自建代理节点，非 443 端口触发风控预警或节点异常直接拖垮业务域名 | **铁律 2（业务物理隔离）**：个人主力代理与自有生产服务器**彻底分机**，生产机零代理进程，消除连坐风险 |
| 部分客户端原生 TUN 的 UDP 53 易被企业零信任客户端 DNS 劫持抢答；纯移动端移植客户端难以做精细进程分流 | **铁律 3（客户端收敛）**：macOS 统一 **Clash Verge Rev（Mihomo 内核）**，手机端统一 **Shadowrocket**，单一主力不混跑 |
| `mode: global` 搭配 `GLOBAL=DIRECT` 等效裸连；开机热点未就绪叠加全局模式直接整机断网 | **铁律 4（规则模式 + 上游持久化）**：默认永远 `mode: rule`；所有定制逻辑写入**全局扩展脚本 `Script.js`**，换新订阅自动继承，绝不手改易被覆盖的生成配置 |
| aTrust 推送的超聚合路由（`1/8`、`2/7`）比普通 TUN（`0/1`）更细，且虚拟地址池与门户 IP 会漂移（如 `198.18/16`、`28/8`、`2.0.0.1`） | **铁律 5（四域分段隔离）**：Clash Fake-IP 固定错开到 **`198.19.0.1/16`**，企业段全量排除出 TUN 与系统代理；遇全隧道抢路由时一键 `netmode work` 去 TUN 保底 |
| Tailscale 后台常态轮询 `log.tailscale.com` / `controlplane.tailscale.com`，经企业 VPN 隧道进入企业内网 DNS 触发 NDR 高危告警 | **铁律 6（合规 0 秒互斥）**：Tailscale / ZeroTier 与企业上下文（含点开 aTrust 登录框瞬间）**绝对互斥**；藏图标无效，必须在网络路径上 0 秒切断 |
| Mac 合盖唤醒或切换手机热点后连接假死；直接重启 Clash 又担心 AI 应用裸连或被断线熔断误杀 | **铁律 7（三守卫协作闭环）**：`ai-killswitch`（断线熔断）+ `clash-watchdog`（先软清连接、再持锁重启）+ `ts-guard`（内网穿透隔离），用 `maintenance.lock` 互不踩脚 |

---

## 架构全景图

```mermaid
flowchart TD
    subgraph Client["Mac 客户端入口与四域分流"]
        A1["域 A: AI 硬绑入口 (AI-Chrome / AI-Codex / AI-Claude / cc / cx)"]
        A2["通用应用: 普通浏览器 / AI IDE / Signal / 微信"]
        A3["域 C & D: 跨国远控 (UU) / ZeroTier / Tailscale"]
        A4["域 B: 企业零信任 VPN (aTrust utun / 198.18.0.0/16)"]
    end

    subgraph Core["Clash Verge Rev (Mihomo :7897 / TUN 198.19.0.1/16 / rule 模式)"]
        C1["AI & Google 策略组 (Fail-Closed: 删 DIRECT 加 REJECT)"]
        C2["国内直连 + 远控进程 + ZeroTier + 自有业务机置顶直连"]
        C3["DNS 引擎: AI 海外 DoH 策略 + respect-rules + 禁 IPv6"]
    end

    subgraph Guards["三道常驻自动化守卫 (macOS LaunchAgent)"]
        G1["ai-killswitch (1s): 7897 离线 10s 自动关闭 AI 桌面端"]
        G2["clash-watchdog (15s): 唤醒/切网先清连接, 不通再持锁重启"]
        G3["ts-guard (1s): 5 重探测企业上下文, 秒停 TS 与 ZeroTier"]
    end

    subgraph Servers["服务端与出口层 (物理隔离)"]
        S1["主力独享 VPS: CN2 GIA (VLESS-Reality:443 + VLESS-TLS:2443)"]
        S2["应急按量备份机场 (仅迁机房/故障过渡, 禁登 AI)"]
        S3["自有生产服务器 (物理隔离, 零代理进程, 置顶直连)"]
    end

    A1 -->|"0ms 硬绑 127.0.0.1:7897"| C1
    A2 -->|"TUN 198.19/16 或系统代理"| Core
    A3 -->|"进程置顶 DIRECT"| C2
    A4 -->|"排除出 TUN 与系统代理"| DirectCorp["物理网卡 en0 -> 企业内网"]

    C1 -->|"AUTO-自动切换 (fallback)"| S1
    C1 -.->|"节点全挂直接阻断"| Reject["REJECT (绝不裸连)"]
    C2 -->|"DIRECT"| DirectCN["物理网卡 en0 -> 国内/远控/自有业务机"]
    DirectCN --> S3
    S1 -.->|"极端故障人工临时切换"| S2

    G2 -->|"写入 30s TTL maintenance.lock"| G1
    G3 -->|"点开 aTrust 即提前隔离"| A3
```

---

## 仓库目录结构

```text
macos-proxy-isolation-kit/
├── README.md                                   # 架构总览与快速上手指南（本文件）
├── clash/
│   ├── Script.example.js                       # Clash Verge 全局扩展脚本模板（四域隔离 + Fail-Closed）
│   └── verge-checklist.md                      # Clash Verge Rev 基础开关清单与 DNS 防打架方案
├── scripts/
│   ├── config.example.env                      # net-mode.sh 本地自定义配置模板
│   └── net-mode.sh                             # 多模式切换（work/coexist/home/zt）与 7 维一键体检
├── guards/
│   ├── ai-killswitch/                          # 守卫 1：Clash 离线 10s 自动熔断 AI 桌面端（防裸连）
│   ├── clash-watchdog/                         # 守卫 2：休眠唤醒/切网两级自愈（清连接 -> 持锁重启）
│   └── ts-guard/                               # 守卫 3：企业 VPN 与 Tailscale/ZeroTier 1 秒互斥隔离
└── docs/
    ├── ai-launchers.md                         # 0ms 硬绑代理的 AI 浏览器启动器与终端 CLI 封装指南
    └── vps-rebuild-sop.md                      # 独享 VPS 免费切机房换 IP 与标准化重建 SOP
```

---

## 四域隔离设计总览

| 流量域 | 覆盖对象 | 路由与安全策略 |
|---|---|---|
| **域 A：AI / Google 敏感域** | Claude / ChatGPT / Gemini / Codex / AI IDE / Google | **Fail-Closed 硬熔断**：敏感策略组删除 `DIRECT`、末尾追加 `REJECT`；高敏网页与 CLI 硬绑 `127.0.0.1:7897`；`ai-killswitch` 断线 10 秒强关兜底 |
| **域 B：企业零信任域** | aTrust / 企业内网域名 / `10.x` / `198.18.0.0/16` / `28.0.0.0/8` / 企业门户公网段 | **单向洁净**：全量排除出 Clash TUN、Fake-IP、域名嗅探与系统代理；Clash Fake-IP 固定错开到 **`198.19.0.1/16`** |
| **域 C：远控与国内直连域** | UU 远程（4 进程）、自有业务服务器、微信海外段、国内网站 | 置顶进程直连 + TUN `mixed` 栈；剔除无 `no-resolve` 的国家直连防 DNS 泄露；末尾补齐 `GEOIP,CN,DIRECT,no-resolve` 与微信 `IP-ASN,132203,DIRECT,no-resolve` |
| **域 D：内网穿透域** | Tailscale + ZeroTier | **与企业上下文 0 秒互斥**：`ts-guard` 1 秒 5 重巡检（含点开 `aTrust` GUI 瞬间提前触发），`AUTO_UP=0` 永不擅自拉起；ZeroTier 禁开机自启并校验 `allowDefault/allowDNS/allowGlobal=0` |

---

## 快速上手（10 分钟完成部署）

### 1. 服务端准备（推荐架构）

- **主力独享出口**：一台美西三网直连 CN2 GIA-E VPS（如搬瓦工 20G CN2 GIA-E，支持多机房免费切换 IP，年付约 170 美元），使用双协议栈：`VLESS + REALITY + Vision (:443)` 为主、`VLESS + TLS (:2443)` 为备，配合订阅内 `AUTO-自动切换 (fallback)` 与海外 DoH `nameserver-policy`。详见 [docs/vps-rebuild-sop.md](docs/vps-rebuild-sop.md)。
- **应急过渡备份**：仅保留一份低价不限时按量机场订阅，专用于 VPS 迁机房重装（约 10 分钟）或单机故障临时应急；**过渡期间严禁打开 Claude / ChatGPT 等高风控账号**。

### 2. 配置 Clash Verge Rev 全局脚本

1. 按 [clash/verge-checklist.md](clash/verge-checklist.md) 检查 Clash Verge Rev 基础设置（核心：`mode: rule`、`verge_mixed_port: 7897`、`tun.stack: mixed`、`enable_dns_settings: false`、`ipv6: false`）。
2. 复制模板为全局扩展脚本并填入你自己的企业域名/门户网段/直连服务器 IP：
   ```bash
   cp clash/Script.example.js \
     "$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/profiles/Script.js"
   # 编辑 Script.js 顶部「用户自定义配置区」后校验语法：
   node --check "$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/profiles/Script.js"
   ```
3. 清空 Wi-Fi 手工残留 DNS 并关闭公网 IPv6 逃逸（开 TUN 时由 `dns-hijack` 自动接管，关 TUN 时平滑回退 DHCP）：
   ```bash
   sudo networksetup -setdnsservers "Wi-Fi" Empty
   sudo networksetup -setv6linklocal "Wi-Fi"
   ```

### 3. 安装 `netmode` 管理工具

```bash
mkdir -p "$HOME/.config/proxy-isolation"
cp scripts/config.example.env "$HOME/.config/proxy-isolation/config.env"
# 按需编辑 ~/.config/proxy-isolation/config.env 中的 SYSTEM_PROXY_BYPASS 与 CORP_TEST_IP

chmod +x scripts/net-mode.sh
# 在 ~/.zshrc 中添加快捷别名（把路径替换为你 clone 的实际路径）：
echo 'alias netmode="$HOME/path/to/macos-proxy-isolation-kit/scripts/net-mode.sh"' >> ~/.zshrc
source ~/.zshrc
```

### 4. 按需安装三道常驻守卫（全部纯用户态、零 `sudo`）

```bash
# 1) AI 断线防裸连熔断守卫（支持 30s 维护锁）
bash guards/ai-killswitch/install.sh

# 2) 休眠唤醒 / 切网两级自动自愈守卫（与 ai-killswitch 持锁联动）
bash guards/clash-watchdog/install.sh

# 3) 企业 VPN × Tailscale / ZeroTier 1 秒互斥守卫
bash guards/ts-guard/install.sh

# （可选）若本机装有 ZeroTier 且需要 1 秒免密自动隔离：
bash guards/ts-guard/privileged/install-zt-ctl.command
```

> 所有守卫均配有独立 `uninstall.sh`，可随时一键无残留卸载。

### 5. 配置 AI 0ms 硬绑入口（强烈推荐）

参考 [docs/ai-launchers.md](docs/ai-launchers.md)，建立硬绑 `127.0.0.1:7897` 的独立 `AI-Chrome` 与终端 `cc`/`cx` 包装函数——即使切到无 TUN 的 `netmode work` 模式，AI 网页与 CLI 也绝无裸连风险。

---

## 多场景日常速查表

| 场景 | 操作命令 / 做法 | 预期效果 |
|---|---|---|
| **上班日常（开 aTrust + 用 AI/IDE）** | 默认保持 `netmode coexist` | Clash TUN (`198.19/16`) 与 aTrust (`198.18/16`) 分段共存；点开 aTrust 登录框瞬间自动停 TS/ZT |
| **企业 VPN 切全隧道抢路由** | `netmode work` | 自动持维护锁关 Clash TUN 避让 aTrust，保留 `7897` + AI 硬绑入口继续正常使用 |
| **居家办公 / 跨国远控** | 彻底退出企业 VPN（菜单栏「完全退出客户端」）→ `netmode home` | 全机 TUN `mixed` 栈；远控进程置顶直连，不被代理拖慢 |
| **休眠唤醒 / 切手机热点后卡顿** | 等待约 15–20 秒自动自愈，或手动执行 `clash-watchdog --heal` | 先 Level 1 无感清陈旧连接，不通再 Level 2 持锁重启，不误杀 AI 应用 |
| **需要临时用 Tailscale / ZeroTier** | 确认已彻底退出企业 VPN 且不在办公网 → 手动 `tailscale up` 或 `netmode zt on` → 用完立即关闭 | 与企业上下文 0 秒并存，避免 NDR 内网穿透告警 |
| **AI 信任分下降 / IP 被风控** | 执行 [docs/vps-rebuild-sop.md](docs/vps-rebuild-sop.md) | 切备用过渡（不登 AI）→ 免费切机房换 IP → 标准化重装验收 |

---

## 一分钟体检与排障口诀

### 一键体检命令

```bash
netmode audit
"$HOME/Library/Application Support/clash-watchdog/bin/clash-watchdog" --status
"$HOME/Library/Application Support/ts-guard/bin/ts-state" --why
```

### 常见症状速查

| 症状 | 最常见根因 | 1 分钟定位与处置 |
|---|---|---|
| 桌面应用一直“正在连接”或国外全挂 | Clash 模式被意外切回 `global` 且 `GLOBAL=DIRECT`，或节点离线 | `netmode audit` 检查 `mode` 是否为 `rule`；确认 `AUTO-自动切换` 节点延迟 |
| aTrust 登录页报“网络请求错误” | 企业门户公网 IP 发生漂移，未在 TUN 排除表内 | `dig +short <企业门户域名>` + `route -n get <门户IP>`，将新 `/24` 加入 `Script.js` 的 `CORP_GATEWAYS` |
| 跨国远控延迟突然翻倍 | 企业 VPN 仍在后台抢走 IPv4 路由 | 检查 `route -n get <远控目标或 8.8.8.8>`；彻底退出企业 VPN（Cmd-Q 关闭窗口 ≠ 退出客户端） |
| 休眠唤醒后网页打不开 | Mihomo 残留休眠前已失效的 TCP/TUN 连接 | 查看 `~/Library/Logs/clash-watchdog/guard.log`，或运行 `clash-watchdog --heal` |
| 企业内网打不开 | 路由被 Clash 吞或内网域名被 Fake-IP / 嗅探改写 | `route -n get <内网IP>`；确认 `CORP_DOMAINS` 已同时写入 `fake-ip-filter` 与 `sniffer.skip-domain` |

> **排障第一原则**：不要盲猜应用哪里坏了，先查三条：`route -n get <目标>`（谁接管路由）、`dig`（谁回答 DNS）、`mode`（是否仍是 `rule`）。

---

## 安全边界与免责声明

1. **严禁篡改企业安全软件**：本套件所有脚本均为纯用户态网络分流与自身应用管控，**绝不修改**企业 VPN 的二进制文件、守护进程或系统防火墙锚点。
2. **绝不穿透企业内网**：`ts-guard` 的设计目标是强制停用个人内网穿透工具以遵守企业合规，切勿在企业 VPN 在线时通过任何隧道转发企业内网资源。
3. **凭据不入库**：使用本模板时，切勿将真实订阅链接、服务器密钥、企业内部域名或公网 IP 提交到公开仓库（`.gitignore` 已默认忽略 `Script.js`、`*.conf`、`*.env`）。

## License

[MIT](LICENSE)
