# AI 0ms 硬绑代理入口指南（浏览器 + 终端 CLI）

即使在关闭 Clash TUN 的 `netmode work` 模式下，只要高风控 AI 网页与终端工具通过显式硬绑入口启动，就能实现 **「代理在线走独享出口，代理离线 0ms 拒连，绝不裸连暴露真实 IP」**。

---

## 一、独立 AI 专用 Chrome 启动器（`AI-Chrome.app`）

思路：用独立的 `user-data-dir` 与原生 Chrome 启动参数把所有流量和 DNS 强绑到 `127.0.0.1:7897`，与日常国内/企业 OA 浏览器完全隔离。

### 启动脚本核心示例

可放在 `/Applications/AI-Chrome.app/Contents/MacOS/launcher`（`chmod +x`），并配最小 `Info.plist`：

```bash
#!/bin/bash
set -euo pipefail

PROXY_HOST="127.0.0.1"
PROXY_PORT="7897"
PROFILE_DIR="$HOME/Library/Application Support/AI-Chrome-Profile"

# 1. 启动前硬门禁：7897 未监听直接弹窗拒启，绝不裸连
if ! /usr/bin/nc -z -w 1 "$PROXY_HOST" "$PROXY_PORT" >/dev/null 2>&1; then
  /usr/bin/osascript -e 'display dialog "检测到本地代理端口 127.0.0.1:7897 未运行！\n为防止真实 IP 暴露，已阻止启动 AI-Chrome。\n请先启动 Clash Verge 后重试。" with title "AI-Chrome 防裸连拦截" buttons {"知道了"} default button 1 with icon stop'
  exit 1
fi

mkdir -p "$PROFILE_DIR"

# 2. 硬绑代理 + 强制远端解析 DNS + 限制 WebRTC 仅走代理路由
exec "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --user-data-dir="$PROFILE_DIR" \
  --proxy-server="socks5://${PROXY_HOST}:${PROXY_PORT}" \
  --host-resolver-rules="MAP * ~NOTFOUND , EXCLUDE ${PROXY_HOST}" \
  --force-webrtc-ip-handling-policy=disable_non_proxied_udp \
  --enforce-webrtc-ip-permission-check \
  "$@"
```

> 同理，基于 Electron 的桌面应用（如 Claude / Codex 桌面端）也可以通过同名包装器在启动前检测 `127.0.0.1:7897` 并注入 `--proxy-server`、`--host-resolver-rules` 参数；运行期间再由 `guards/ai-killswitch` 提供持续断线熔断兜底。

---

## 二、终端 AI CLI 硬熔断包装（`~/.zshrc`）

把下面片段加入 `~/.zshrc`，日常用 `cc` 启动 Claude Code、用 `cx` 启动 Codex CLI：

```zsh
# AI CLI 强绑本地 SOCKS5H 代理，端口离线直接拒绝执行（0ms 防裸连）
ai_exec() {
  local proxy_host="127.0.0.1"
  local proxy_port="7897"
  if ! /usr/bin/nc -z -w 1 "$proxy_host" "$proxy_port" >/dev/null 2>&1; then
    echo "⛔ Clash 代理端口 ${proxy_host}:${proxy_port} 未运行，拒绝启动：$*" >&2
    return 1
  fi
  env \
    ALL_PROXY="socks5h://${proxy_host}:${proxy_port}" \
    all_proxy="socks5h://${proxy_host}:${proxy_port}" \
    HTTPS_PROXY="http://${proxy_host}:${proxy_port}" \
    https_proxy="http://${proxy_host}:${proxy_port}" \
    HTTP_PROXY="http://${proxy_host}:${proxy_port}" \
    http_proxy="http://${proxy_host}:${proxy_port}" \
    NO_PROXY="localhost,127.0.0.1,::1" \
    no_proxy="localhost,127.0.0.1,::1" \
    "$@"
}

alias cc='ai_exec claude'
alias cx='ai_exec codex'
```

### 验证方式

1. Clash 运行时执行 `ai_exec curl -s https://ipinfo.io/json`，应返回你的独享 VPS IP；
2. 退出 Clash 后执行 `ai_exec curl -s https://ipinfo.io/json`，应立即报错 `⛔ Clash 代理端口 127.0.0.1:7897 未运行，拒绝启动`，不会发出任何直连数据包。
