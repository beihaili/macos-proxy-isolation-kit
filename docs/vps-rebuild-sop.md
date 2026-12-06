# 独享 VPS 免费切机房换 IP 与标准化重建 SOP

> **适用场景**：自建独享代理 VPS（以支持多机房免费切换的搬瓦工 `CN2 GIA-E` 套餐为例）遇到 AI 平台 IP 信任分下降或风控波动时，**不花钱买新机、不中断日常网络**，完成「过渡切换 → 免费换机房/换全新 IPv4 → 重装 Ubuntu 24.04 → 自动化全量部署 → 质量门禁验收 → 正式切换」的完整闭环。

---

## 一、核心避坑铁律

1. **绝不在自有生产业务服务器上合租个人代理**：生产业务机只跑业务服务，个人代理使用独立专职小鸡，彻底隔离连坐风险。
2. **迁机房前必须先切过渡线路**：动手前确认本机当前出口不是待迁 VPS；切到备用按量机场并验证 `generate_204 = 204` 后再操作（**过渡期 10 分钟内严禁打开 Claude / ChatGPT / Codex**，防共享脏 IP 污染会话）。
3. **Clash Verge 保持 `enable_dns_settings: false`**：防止默认 DNS 覆写清空订阅自带的 AI `nameserver-policy` 与 `respect-rules: true`；所有本机四域隔离逻辑由全局 `Script.js` 自动继承。
4. **重启 Clash Verge 必须持有 `maintenance.lock`**：在切换订阅重启前写入 `~/Library/Application Support/ai-killswitch/maintenance.lock`（或使用已内置持锁逻辑的 `netmode`），避免 `ai-killswitch` 误杀正在运行的 AI 应用。
5. **凭据仅存本机 `0600` 文件**：服务器密码、SSH 私钥、订阅链接与面板凭据全部本地 `chmod 600` 保管，绝不提交 Git 或贴入第三方聊天窗口。

---

## 二、六步标准执行流程

### 第 1 步：前置体检与过渡解耦

1. 本机运行 `netmode audit`，确认当前网络状态与三道守卫正常。
2. 确认待迁 VPS 上没有未迁出的附带服务或被其他业务引用的端口；如有，先打包拉回本机备份。
3. 将 Clash Verge 切换至备用过渡订阅，验证代理可达且出口 IP 已非待迁 VPS：
   ```bash
   curl --proxy socks5h://127.0.0.1:7897 -s -o /dev/null -w '%{http_code}\n' https://www.gstatic.com/generate_204
   # 期望输出：204
   ```

### 第 2 步：控制面板免费切机房 + 重装 Ubuntu 24.04

1. 登录 VPS 控制面板（以 KiwiVM 为例）→ **Migrate to another DC**：
   - 美西三网直连 CN2 GIA-E / CMIN2 / CUP 常见优先切换顺序：**`DC6 [USCA_6]`** ↔ **`San Jose [USCA_SJC5]`** ↔ **`DC9 [USCA_9]`**。
   - 机房迁移免费（0 美元，仅消耗已用磁盘传输流量），完成后自动分配全新公网 IPv4。
2. 切完进入 **Install new OS** → 选择 **`ubuntu-24.04-x86_64`** → 执行重装（约 2–3 分钟）。
3. 在面板主控页确认状态 `Running`，记录 **新公网 IPv4 (`<NEW_IP>`)**、**SSH 端口 (`<SSH_PORT>`)** 与临时 root 密码。

### 第 3 步：自动化全量部署与 34 项验收

> 以下以社区成熟的标准化部署项目 [`nevertoday/xiaoxiaodong-vps`](https://github.com/nevertoday/xiaoxiaodong-vps) 为例（你也可以替换为自己熟悉的 Xray / Sing-box 部署脚本）。

1. 拉取最新部署仓库至临时目录（不污染本地工作区）：
   ```bash
   gh repo clone nevertoday/xiaoxiaodong-vps /tmp/vps-deploy-kit -- --depth 1
   ```
2. 清理 `~/.ssh/config` 与旧主机密钥中的旧别名，建立免密 SSH 连接（密码通过系统弹窗或用完即删的 `0600` 文件传递）：
   ```bash
   SKILL="/tmp/vps-deploy-kit/skills/xiaoxiaodong-vps"
   bash "$SKILL/scripts/local/connect.sh" \
     --alias my-proxy --host <NEW_IP> --port <SSH_PORT> --user root --password-dialog
   ```
3. 依次执行全阶段部署与全量自检（按自己套餐调整月流量配额与重置日）：
   ```bash
   R="$SKILL/scripts/local/remote.sh"
   bash "$R" my-proxy upload
   bash "$R" my-proxy init --ip <NEW_IP> --alias my-proxy --timezone America/Los_Angeles --quota-gb 1000 --reset-day 1
   bash "$R" my-proxy base
   bash "$R" my-proxy cert
   bash "$R" my-proxy xui
   bash "$R" my-proxy sub
   bash "$R" my-proxy cliproxy
   bash "$R" my-proxy maint
   bash "$R" my-proxy verify --full
   bash "$R" my-proxy save --lang zh
   ```
   - **部署门禁**：`verify --full` 必须全部 **PASS**；生成的订阅链接与账号凭据妥善保存在本机 `0600` 文件中。

### 第 4 步：更新本机 Clash Verge 订阅并验收基础连通

1. 本机直连验证新服务器自托管 HTTPS 端口可达：
   ```bash
   curl -sS -o /dev/null -w '%{http_code}\n' https://<NEW_IP>:2096/
   # 期望返回：404（说明 HTTPS 证书与 Nginx 服务已正常响应）
   ```
2. 在 Clash Verge Rev 中更新主力订阅链接，确认代理组均指向 `AUTO-自动切换`（主 `VLESS-Reality :443` + 备 `VLESS-TLS :2443`）。
3. 首次切换后等待 10–15 秒拉齐规则集与 GeoIP/ASN 数据库，复核：
   - 主/备节点延迟处于正常区间（美西 CN2 GIA 一般约 160–250ms）；
   - `dns.respect-rules: true`、AI `nameserver-policy`、`GEOIP,CN,DIRECT,no-resolve`、`IP-ASN,132203,DIRECT,no-resolve` 及新服务器 IP 直连规则均已生效。

### 第 5 步：新 IP 质量门禁（不达标直接免费重切）

在硬绑代理的独立浏览器（`AI-Chrome`）中打开 IP 质量与防泄露检测页（例如 `https://ip.net.coffee/claude/` 或同类检测站），逐项核验：

- **AI 平台 IP 信任评分 ≥ 70 分**（纯净级别）；
- **DNS 泄露检测**：无泄露（全部显示海外 DoH，绝无国内运营商/公共 DNS）；
- **WebRTC UDP 泄露检测**：无泄露（仅显示 `<NEW_IP>`）；
- **风控黑名单**：Proxy / Tor / 滥用标记清白。

> 若评分不达标，直接回到第 2 步免费切换到下一个美西 CN2 GIA 机房，直到获得高分纯净 IP。

### 第 6 步：收尾清理与多端同步

1. 清理临时目录：`rm -rf /tmp/vps-deploy-kit`。
2. 如在 `~/Library/Application Support/clash-watchdog/config.conf` 中手动填过 `PROXY_SERVER_IP`，更新为 `<NEW_IP>`（若留空则新版 `clash-watchdog` 会自动从 `clash-verge.yaml` 识别，无需手改）。
3. 运行全链路体检确认全项 `[OK]`：
   ```bash
   netmode audit
   "$HOME/Library/Application Support/ai-killswitch/bin/ai-killswitch" --status
   "$HOME/Library/Application Support/clash-watchdog/bin/clash-watchdog" --status
   ```
4. 手机端 **Shadowrocket** 同步导入新版订阅链接，确保移动端与桌面端共享同一个纯净独享出口。
