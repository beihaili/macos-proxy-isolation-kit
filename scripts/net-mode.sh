#!/bin/bash
# net-mode.sh —— macOS 四域隔离模式切换与全链路体检工具
#
# 用法：
#   net-mode.sh work              # 上班保底模式：关闭 Clash TUN，仅保留本地代理端口 + AI 显式硬绑
#   net-mode.sh coexist           # 默认共存模式：Clash TUN (198.19/16) 与 aTrust (198.18/16) 分段隔离
#   net-mode.sh home              # 居家全机 TUN 模式（检测到企业上下文在线时自动拒绝）
#   net-mode.sh zt on|off|status  # 按需启停 ZeroTier（外部协作私网，与企业上下文严格互斥）
#   net-mode.sh audit             # 全链路防泄露与冲突体检（默认）
#   net-mode.sh status            # 同 audit
set -u

USER_CONF="$HOME/.config/proxy-isolation/config.env"
CV_DIR="$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
VERGE_YAML="$CV_DIR/verge.yaml"
CONFIG_YAML="$CV_DIR/config.yaml"
RUNTIME_YAML="$CV_DIR/clash-verge.yaml"
TS_BIN="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
TS_STATE="$HOME/Library/Application Support/ts-guard/bin/ts-state"
KS_LOCK="$HOME/Library/Application Support/ai-killswitch/maintenance.lock"
ZT_CTL="/usr/local/libexec/zt-ctl"
ZT_PLIST="/Library/LaunchDaemons/com.zerotier.one.plist"

# 默认参数（可被 ~/.config/proxy-isolation/config.env 覆盖）
PROXY_PORT=7897
SYSTEM_PROXY_BYPASS="198.18.0.0/16,28.0.0.0/8,*.corp.example.com,*.corp.internal,*.sangfor.com.cn,*.sangfor.com,captive.apple.com,*.captive.apple.com,www.appleiphonecell.com,www.airport.us,www.ibook.info,www.itools.info,www.thinkdifferent.us,netcts.cdn-apple.com"
CORP_TEST_IP=""
AI_LAUNCHER_APPS="AI-Chrome AI-Claude AI-Codex"

if [ -f "$USER_CONF" ]; then
  # shellcheck disable=SC1090
  . "$USER_CONF"
fi

LOCK_HELD=0
acquire_maint_lock() {
  mkdir -p "$(dirname "$KS_LOCK")"
  touch "$KS_LOCK"
  LOCK_HELD=1
}

refresh_maint_lock() {
  [ "$LOCK_HELD" = "1" ] && touch "$KS_LOCK" 2>/dev/null || true
}

release_maint_lock() {
  if [ "$LOCK_HELD" = "1" ]; then
    rm -f "$KS_LOCK" 2>/dev/null || true
    LOCK_HELD=0
  fi
}

trap release_maint_lock EXIT INT TERM

ts_state_str() {
  [ -x "$TS_BIN" ] || { echo "NotInstalled"; return; }
  "$TS_BIN" status --json 2>/dev/null \
    | sed -n 's/.*"BackendState": *"\([A-Za-z]*\)".*/\1/p' | head -1
}

zt_running() {
  pgrep -x zerotier-one >/dev/null 2>&1 && return 0
  ifconfig 2>/dev/null | awk '
    /^feth[0-9]+:/ { in_feth=1; next }
    /^[a-zA-Z0-9]+:/ { in_feth=0 }
    in_feth && $1 == "inet" { found=1 }
    END { exit(found ? 0 : 1) }
  '
}

zt_if_str() {
  ifconfig 2>/dev/null | awk '
    /^feth[0-9]+:/ { iface=$1; sub(/:$/, "", iface); in_feth=1; next }
    /^[a-zA-Z0-9]+:/ { in_feth=0 }
    in_feth && $1 == "inet" { print iface"="$2 }
  ' | tr '\n' ' ' | sed 's/ *$//'
}

zt_ctl_ready() {
  [ -x "$ZT_CTL" ] && sudo -n "$ZT_CTL" status >/dev/null 2>&1
}

zt_check_local_confs() {
  local conf_dir="/Library/Application Support/ZeroTier/One/networks.d"
  local bad="" f base key
  [ -d "$conf_dir" ] || { echo "NO_DIR"; return 0; }
  for f in "$conf_dir"/*.local.conf; do
    [ -r "$f" ] || continue
    base=$(basename "$f" .local.conf)
    for key in allowDefault allowDNS allowGlobal; do
      if grep -qE "^${key}=1" "$f" 2>/dev/null; then
        bad="${bad:+${bad}, }${base}:${key}=1"
      fi
    done
  done
  if [ -n "$bad" ]; then
    echo "$bad"
    return 1
  fi
  return 0
}

ensure_ts_stopped() {
  local st
  st=$(ts_state_str)
  if [ "$st" = "Running" ]; then
    echo "→ 先停止 Tailscale（确保与企业 VPN 0 秒并存）..."
    "$TS_BIN" down >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5; do
      [ "$(ts_state_str)" != "Running" ] && break
      sleep 1
    done
  fi
}

ensure_zt_stopped() {
  if zt_running; then
    echo "→ 先停止 ZeroTier（确保与企业环境 0 秒并存）..."
    osascript -e 'quit app "ZeroTier"' >/dev/null 2>&1 || true
    pkill -f "/Applications/ZeroTier.app/Contents/" >/dev/null 2>&1 || true
    if zt_ctl_ready; then
      sudo -n "$ZT_CTL" stop >/dev/null 2>&1 || true
    elif [ -f "$ZT_PLIST" ]; then
      echo "  需要管理员密码停止系统级 ZeroTier 守护进程（安装 install-zt-ctl.command 后可免密自动停）："
      sudo /bin/launchctl disable system/com.zerotier.one 2>/dev/null || true
      sudo /bin/launchctl bootout system/com.zerotier.one 2>/dev/null \
        || sudo /bin/launchctl bootout system "$ZT_PLIST" 2>/dev/null || true
    fi
  fi
}

zt_on() {
  if [ ! -f "$ZT_PLIST" ]; then
    echo "未检测到 ZeroTier（缺少 $ZT_PLIST）"
    exit 1
  fi
  if [ -x "$TS_STATE" ] && "$TS_STATE" >/dev/null 2>&1; then
    echo "⛔ 检测到企业网络 / aTrust 在线（CORP_ONLINE），拒绝启动 ZeroTier！"
    "$TS_STATE" --why
    echo "   请先彻底退出企业 VPN 并离开办公网，确认非企业上下文后再执行：netmode zt on"
    exit 1
  fi
  echo "→ 按需启动 ZeroTier（纯无头后台模式，仅限非企业上下文）..."
  local bad_flags
  if ! bad_flags=$(zt_check_local_confs); then
    echo "⚠️  安全告警：ZeroTier 本地策略发现危险开关开启（${bad_flags}）！"
    echo "   外部网络管理员可能据此劫持默认路由或 DNS，请在 networks.d/*.local.conf 中改回 0！"
  fi
  if zt_ctl_ready; then
    sudo -n "$ZT_CTL" start >/dev/null
  else
    sudo /bin/launchctl enable system/com.zerotier.one 2>/dev/null || true
    sudo /bin/launchctl bootstrap system "$ZT_PLIST" 2>/dev/null \
      || sudo /bin/launchctl kickstart -k system/com.zerotier.one
  fi
  local i zif
  for i in $(seq 1 10); do
    zif=$(zt_if_str)
    if [ -n "$zif" ]; then
      echo "✓ ZeroTier 已上线：${zif}（${i}s）"
      echo "  用完后请运行：netmode zt off（若已安装 zt-ctl，aTrust 上线也会 1 秒内自动停掉它）"
      return 0
    fi
    sleep 1
  done
  echo "⚠️  ZeroTier 守护进程已启动，但 10 秒内尚未拿到虚拟网卡 IP，请运行 netmode zt status 检查。"
}

zt_off() {
  echo "→ 停止 ZeroTier 并禁用开机自启..."
  osascript -e 'quit app "ZeroTier"' >/dev/null 2>&1 || true
  pkill -f "/Applications/ZeroTier.app/Contents/" >/dev/null 2>&1 || true
  if zt_ctl_ready; then
    sudo -n "$ZT_CTL" stop >/dev/null
  elif [ -f "$ZT_PLIST" ]; then
    sudo /bin/launchctl disable system/com.zerotier.one 2>/dev/null || true
    sudo /bin/launchctl bootout system/com.zerotier.one 2>/dev/null \
      || sudo /bin/launchctl bootout system "$ZT_PLIST" 2>/dev/null || true
  fi
  sleep 1
  if zt_running; then
    echo "⚠️  ZeroTier 似乎仍在运行，请检查权限或运行 sudo launchctl bootout system/com.zerotier.one"
    exit 1
  else
    echo "✓ ZeroTier 已彻底停止且已禁用开机自启（零后台 UDP 9993 流量）"
  fi
}

zt_status() {
  local corp_status="UNKNOWN"
  [ -x "$TS_STATE" ] && corp_status=$("$TS_STATE" 2>/dev/null || true)
  local run_s="Stopped"
  zt_running && run_s="Running"
  local zif
  zif=$(zt_if_str)
  echo "企业上下文    : ${corp_status}"
  echo "ZeroTier 状态 : ${run_s}${zif:+ (${zif})}"
  if zt_ctl_ready; then
    echo "免密自动隔离  : 已武装（$(sudo -n "$ZT_CTL" status 2>/dev/null)）"
  else
    echo "免密自动隔离  : 未武装（运行 guards/ts-guard/privileged/install-zt-ctl.command 启用）"
  fi
  if [ "$corp_status" = "CORP_ONLINE" ] && [ "$run_s" = "Running" ]; then
    echo "[FAIL] 严重告警：ZeroTier 与企业环境同时在线！请立即执行：netmode zt off"
    exit 1
  fi
}

quit_clash() {
  acquire_maint_lock
  echo "→ 持 ai-killswitch 维护锁，优雅关闭 Clash Verge..."
  osascript -e 'quit app "Clash Verge"' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6; do
    refresh_maint_lock
    pgrep -f "/Applications/Clash Verge.app/Contents/MacOS/clash-verge" >/dev/null 2>&1 || break
    sleep 1
  done
  pkill -f "/Applications/Clash Verge.app/Contents/MacOS/clash-verge" >/dev/null 2>&1 || true
  sleep 1
  refresh_maint_lock
}

patch_clash_mode() {
  local tun_bool="$1" # True or False
  python3 - "$VERGE_YAML" "$CONFIG_YAML" "$tun_bool" "$SYSTEM_PROXY_BYPASS" <<'PYEOF'
import sys, yaml

verge_path, config_path, tun_str, bypass = sys.argv[1:5]
tun_bool = (tun_str == "True")

with open(verge_path, "r", encoding="utf-8") as f:
    v = yaml.safe_load(f) or {}

v["enable_tun_mode"] = tun_bool
v["enable_system_proxy"] = True
v["enable_proxy_guard"] = True
v["enable_dns_settings"] = False
v["system_proxy_bypass"] = bypass

with open(verge_path, "w", encoding="utf-8") as f:
    yaml.safe_dump(v, f, allow_unicode=True, sort_keys=False)

with open(config_path, "r", encoding="utf-8") as f:
    c = yaml.safe_load(f) or {}

c["mode"] = "rule"
c["ipv6"] = False
c.setdefault("tun", {})
c["tun"]["stack"] = "mixed"

with open(config_path, "w", encoding="utf-8") as f:
    yaml.safe_dump(c, f, allow_unicode=True, sort_keys=False)
PYEOF
}

start_clash_and_wait() {
  echo "→ 启动 Clash Verge 并等待 127.0.0.1:${PROXY_PORT} 连续稳定..."
  open -a "Clash Verge"
  local i stable=0
  for i in $(seq 1 25); do
    refresh_maint_lock
    if /usr/bin/nc -z -w 1 127.0.0.1 "$PROXY_PORT" >/dev/null 2>&1; then
      stable=$((stable + 1))
      if [ "$stable" -ge 3 ]; then
        release_maint_lock
        echo "✓ Clash Verge 代理端口 127.0.0.1:${PROXY_PORT} 已稳定就绪 (${i}s)"
        return 0
      fi
    else
      stable=0
    fi
    sleep 1
  done
  release_maint_lock
  echo "⚠️  等待 25 秒后 127.0.0.1:${PROXY_PORT} 仍未响应，请检查 Clash Verge 界面。"
  return 1
}

run_audit() {
  echo "================ 全链路网络体检 ================"
  # 1. Clash Verge 与本地代理端口
  if /usr/bin/nc -z -w 2 127.0.0.1 "$PROXY_PORT" >/dev/null 2>&1; then
    echo "[OK] Clash 代理端口 127.0.0.1:${PROXY_PORT} 在线"
  else
    echo "[WARN] Clash 代理端口 127.0.0.1:${PROXY_PORT} 未监听（AI 硬绑入口将自动拒连）"
  fi

  # 2. 直接检查 Clash Verge 生效运行态配置
  if [ -r "$VERGE_YAML" ] && [ -r "$RUNTIME_YAML" ]; then
    python3 - "$VERGE_YAML" "$RUNTIME_YAML" <<'PYEOF'
import sys, yaml

verge_p, rt_p = sys.argv[1:3]
with open(verge_p, "r", encoding="utf-8") as f:
    v = yaml.safe_load(f) or {}
with open(rt_p, "r", encoding="utf-8") as f:
    c = yaml.safe_load(f) or {}

tun_on = bool(v.get("enable_tun_mode"))
sys_on = bool(v.get("enable_system_proxy"))
dns_ovr = bool(v.get("enable_dns_settings"))
mode = c.get("mode")
print(f"模式状态      : mode={mode} | TUN={'开启(居家/共存)' if tun_on else '关闭(上班去TUN)'} | 系统代理={'开' if sys_on else '关'} | DNS覆写={'开(警告!)' if dns_ovr else '关(正常)'}")

dns = c.get("dns") or {}
tun = c.get("tun") or {}
fake_range = dns.get("fake-ip-range")
ns_policy_cnt = len(dns.get("nameserver-policy") or {})
print(f"DNS 与 FakeIP : listen={dns.get('listen')} | fake-ip={fake_range} | respect-rules={dns.get('respect-rules')} | AI策略数={ns_policy_cnt}")
print(f"IPv6 与 TUN   : ipv6={c.get('ipv6')} | dns.ipv6={dns.get('ipv6')} | tun.stack={tun.get('stack')} | dns-hijack={tun.get('dns-hijack')}")

bad_groups = []
for g in c.get("proxy-groups") or []:
    name = g.get("name")
    if name in ("AI-人工智能", "GOOGLE-谷歌", "PROXY-代理", "PROXY", "AUTO-自动切换"):
        ps = g.get("proxies") or []
        if "DIRECT" in ps:
            bad_groups.append(name)
if bad_groups:
    print(f"[FAIL] 敏感分组仍含 DIRECT: {bad_groups}")
else:
    print("[OK] 敏感代理分组均已移除 DIRECT（Fail-Closed）")

rules = c.get("rules") or []
has_de = any(isinstance(r, str) and r.strip().startswith("GEOIP,DE,") and "no-resolve" not in r for r in rules)
has_bare_cn = any(isinstance(r, str) and r.strip() == "GEOIP,CN,DIRECT" for r in rules)
has_cn_nr = any(isinstance(r, str) and r.strip() == "GEOIP,CN,DIRECT,no-resolve" for r in rules)
has_tx_asn = any(isinstance(r, str) and r.startswith("IP-ASN,132203,") for r in rules)
has_zt_rt = any(isinstance(r, str) and r.strip() == "PROCESS-NAME,zerotier-one,DIRECT" for r in rules)
print(f"规则防泄露    : 无no-resolve GEOIP,DE={'残留!(FAIL)' if has_de else '已清除(OK)'} | GEOIP,CN,no-resolve={'OK' if (has_cn_nr and not has_bare_cn) else '异常'} | 微信ASN132203={'OK' if has_tx_asn else '缺失'} | ZeroTier直连={'OK' if has_zt_rt else '未配置'}")
PYEOF
  else
    echo "[WARN] 未找到 Clash Verge 配置文件：$VERGE_YAML / $RUNTIME_YAML"
  fi

  # 3. 虚拟网卡与路由冲突检查
  local clash_utun
  clash_utun=$(ifconfig 2>/dev/null | awk '/^utun/{i=$1} /inet (198\.18\.0\.1|198\.19\.0\.1) /{print i, $2}')
  echo "Clash 虚拟网卡: ${clash_utun:-无（去 TUN 模式，零双 TUN 冲突）}"

  local r_198_18 r_corp
  r_198_18=$(route -n get 198.18.0.10 2>/dev/null | awk '/interface:/{print $2}')
  if [ -n "$CORP_TEST_IP" ]; then
    r_corp=$(route -n get "$CORP_TEST_IP" 2>/dev/null | awk '/interface:/{print $2}')
    echo "路由归属检查  : 198.18.0.10 -> ${r_198_18:-?} | 内网测试IP ${CORP_TEST_IP} -> ${r_corp:-?}"
  else
    echo "路由归属检查  : 198.18.0.10 -> ${r_198_18:-?}"
  fi

  # 4. 企业 VPN 与 Tailscale / ZeroTier 互斥检查
  local corp_status ts_st zt_st zt_if
  if [ -x "$TS_STATE" ]; then
    corp_status=$("$TS_STATE" 2>/dev/null || true)
  else
    corp_status="UNKNOWN"
  fi
  ts_st=$(ts_state_str)
  zt_st="Stopped"
  zt_running && zt_st="Running"
  zt_if=$(zt_if_str)
  echo "内网穿透互斥  : 上下文=${corp_status:-?} | Tailscale=${ts_st:-?} | ZeroTier=${zt_st}${zt_if:+ (${zt_if})}"
  if [ "$corp_status" = "CORP_ONLINE" ] && [ "$ts_st" = "Running" ]; then
    echo "[FAIL] 严重告警：企业上下文与 Tailscale 同时在线！请立即 tailscale down！"
  else
    echo "[OK] 企业上下文与 Tailscale 互斥正常"
  fi
  if [ "$corp_status" = "CORP_ONLINE" ] && [ "$zt_st" = "Running" ]; then
    echo "[FAIL] 严重告警：企业上下文与 ZeroTier 同时在线！请立即执行 netmode zt off！"
  else
    echo "[OK] 企业上下文与 ZeroTier 互斥正常"
  fi
  if zt_ctl_ready; then
    echo "[OK] ZeroTier 免密自动隔离已武装（$(sudo -n "$ZT_CTL" status 2>/dev/null)）"
  elif [ -f "$ZT_PLIST" ]; then
    echo "[WARN] ZeroTier 免密自动隔离未安装（当前仅弹窗提醒；请运行 guards/ts-guard/privileged/install-zt-ctl.command）"
  fi
  local zt_bad_flags
  if zt_bad_flags=$(zt_check_local_confs); then
    [ "$zt_bad_flags" != "NO_DIR" ] && echo "[OK] ZeroTier 外部路由防护正常（allowDefault=0 / allowDNS=0 / allowGlobal=0）"
  else
    echo "[FAIL] ZeroTier 外部路由防护异常：${zt_bad_flags}（存在外部路由/DNS 劫持风险！）"
  fi
  if pgrep -f "ts-guard" >/dev/null 2>&1; then
    echo "[OK] ts-guard 守卫进程在线"
  else
    echo "[WARN] ts-guard 守卫未运行"
  fi

  # 5. 物理网卡公网 IPv6 检查
  local pub_v6
  pub_v6=$(ifconfig 2>/dev/null | awk '/^[a-z]/{i=$1} $1=="inet6" && i!~/^(utun|lo|bridge|awdl|llw|gif|stf|anpi|ap)/ && $2!~/^(fe80|fd|fc|::1|2001:0:|2002:)/ {print i, $2}' | head -n 3)
  if [ -n "$pub_v6" ]; then
    echo "[INFO] 物理网卡存在公网 IPv6（建议设为仅本地链接防逃逸）："
    echo "       $pub_v6"
    echo "       一键关闭命令：sudo networksetup -setv6linklocal Wi-Fi"
  else
    echo "[OK] 物理网卡无公网 IPv6 逃逸口"
  fi

  # 6. 通过本地 SOCKS5H 验证 AI 出口与默认出口（远端解析 DNS，不查本机/企业 DNS）
  if /usr/bin/nc -z -w 2 127.0.0.1 "$PROXY_PORT" >/dev/null 2>&1; then
    local ai_exit exit_info
    ai_exit=$(curl --proxy "socks5h://127.0.0.1:${PROXY_PORT}" -s --max-time 8 https://chatgpt.com/cdn-cgi/trace 2>/dev/null \
      | awk -F= '/^ip=/{ip=$2} /^loc=/{loc=$2} END{if(ip) printf "%s (%s)", ip, loc; else print "超时或查询失败"}')
    exit_info=$(curl --proxy "socks5h://127.0.0.1:${PROXY_PORT}" -s --max-time 8 https://ipinfo.io/json 2>/dev/null \
      | python3 -c 'import sys,json; d=json.load(sys.stdin); print("%s (%s, %s, %s)" % (d.get("ip"), d.get("country"), d.get("city"), d.get("org")))' 2>/dev/null || echo "超时或查询失败")
    echo "AI 策略出口   : $ai_exit"
    echo "默认代理出口  : $exit_info"
  fi

  # 7. AI 启动器与双守卫状态检查
  local app
  for app in $AI_LAUNCHER_APPS; do
    if [ -x "/Applications/${app}.app/Contents/MacOS/launcher" ]; then
      echo "[OK] /Applications/${app}.app 已就绪（硬绑 127.0.0.1:${PROXY_PORT}）"
    else
      echo "[INFO] 未检测到 /Applications/${app}.app（如使用自定义名称可在 config.env 中调整 AI_LAUNCHER_APPS）"
    fi
  done
  if pgrep -f "ai-killswitch --loop" >/dev/null 2>&1; then
    echo "[OK] ai-killswitch 断线熔断守卫在线"
  else
    echo "[WARN] ai-killswitch 断线熔断守卫未运行"
  fi
  if pgrep -f "clash-watchdog --loop" >/dev/null 2>&1; then
    echo "[OK] clash-watchdog 休眠/切网自愈守卫在线"
  else
    echo "[WARN] clash-watchdog 休眠/切网自愈守卫未运行"
  fi
  echo "================================================"
}

case "${1:-audit}" in
  work)
    echo "=== 切换到【上班去 TUN 模式】：仅保留本地代理 + AI 显式硬绑 ==="
    ensure_ts_stopped
    ensure_zt_stopped
    quit_clash
    patch_clash_mode False
    start_clash_and_wait
    echo
    run_audit
    ;;
  coexist)
    echo "=== 切换到【共存模式】：Clash TUN (198.19/16) 与 aTrust (198.18/16) 分段隔离 ==="
    ensure_ts_stopped
    ensure_zt_stopped
    quit_clash
    patch_clash_mode True
    start_clash_and_wait
    echo
    run_audit
    ;;
  home)
    echo "=== 切换到【居家模式】：全机 Clash TUN（Fake-IP 198.19/16） ==="
    if [ -x "$TS_STATE" ] && "$TS_STATE" >/dev/null 2>&1; then
      echo "⛔ 检测到企业 VPN 仍在线（CORP_ONLINE），拒绝开启居家全机 TUN！"
      echo "   请先彻底退出企业 VPN，等 5 秒后再执行：$0 home"
      exit 1
    fi
    quit_clash
    patch_clash_mode True
    start_clash_and_wait
    echo
    run_audit
    ;;
  zt)
    case "${2:-status}" in
      on|up|start)    zt_on ;;
      off|down|stop)  zt_off ;;
      status)         zt_status ;;
      *)
        echo "用法: $0 zt [on|off|status]"
        exit 1
        ;;
    esac
    ;;
  audit|status)
    run_audit
    ;;
  *)
    echo "用法: $0 [work|coexist|home|zt <on|off|status>|audit|status]"
    exit 1
    ;;
esac
