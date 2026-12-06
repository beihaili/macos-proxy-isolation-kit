#!/bin/bash
# install-zt-ctl.command —— 安装 ZeroTier 最小权限控权助手（一次授权，后续全自动 1 秒隔离）
#
# 做什么：
#   1. 安装 /usr/local/libexec/zt-ctl（root:wheel 0755，仅允许 start/stop/status 三个固定动作）
#   2. 写入 /etc/sudoers.d/local-zt-ctl（仅放行上述 3 条精确命令，visudo 校验通过才落盘）
#   3. 立即禁用 com.zerotier.one 开机自启（改为按需 netmode zt on/off）
#   4. 若当前判定为企业上下文（CORP_ONLINE），立即停止 ZeroTier
set -euo pipefail

CURRENT_USER="${SUDO_USER:-$(id -un)}"
ZT_CTL="/usr/local/libexec/zt-ctl"
SUDOERS_FILE="/etc/sudoers.d/local-zt-ctl"
TS_STATE="$HOME/Library/Application Support/ts-guard/bin/ts-state"

echo "=============================================================="
echo " 安装 ZeroTier 互斥隔离控权助手 (zt-ctl)"
echo "=============================================================="
echo " 当前用户    : $CURRENT_USER"
echo " 安装脚本    : $ZT_CTL (root:wheel 0755)"
echo " sudoers 规则: $SUDOERS_FILE (仅放行 zt-ctl start/stop/status)"
echo " 自启策略    : 立即禁用 com.zerotier.one 开机自启"
echo

sudo -v

echo "[1/4] 写入 $ZT_CTL ..."
sudo mkdir -p /usr/local/libexec
sudo tee "$ZT_CTL" >/dev/null <<'EOF'
#!/bin/bash
# zt-ctl —— ZeroTier LaunchDaemon 受限控权助手（仅操作 com.zerotier.one）
set -euo pipefail

LABEL="com.zerotier.one"
PLIST="/Library/LaunchDaemons/com.zerotier.one.plist"

if [ ! -f "$PLIST" ]; then
  echo "ZeroTier LaunchDaemon plist 未找到: $PLIST" >&2
  exit 1
fi

case "${1:-}" in
  stop)
    /bin/launchctl disable "system/${LABEL}" 2>/dev/null || true
    /bin/launchctl bootout "system/${LABEL}" 2>/dev/null || /bin/launchctl bootout system "$PLIST" 2>/dev/null || true
    /bin/sleep 0.5
    if /usr/bin/pgrep -x zerotier-one >/dev/null 2>&1; then
      /usr/bin/pkill -TERM -x zerotier-one 2>/dev/null || true
      /bin/sleep 0.5
    fi
    if /usr/bin/pgrep -x MacEthernetTapAgent >/dev/null 2>&1; then
      /usr/bin/pkill -TERM -x MacEthernetTapAgent 2>/dev/null || true
    fi
    echo "stopped"
    ;;
  start)
    /bin/launchctl enable "system/${LABEL}" 2>/dev/null || true
    if /bin/launchctl print "system/${LABEL}" >/dev/null 2>&1; then
      /bin/launchctl kickstart -k "system/${LABEL}"
    else
      /bin/launchctl bootstrap system "$PLIST"
    fi
    echo "started"
    ;;
  status)
    run_st="Stopped"
    /usr/bin/pgrep -x zerotier-one >/dev/null 2>&1 && run_st="Running"
    boot_st="enabled"
    if /bin/launchctl print-disabled system 2>/dev/null | /usr/bin/grep -q "\"${LABEL}\" => disabled"; then
      boot_st="disabled"
    fi
    zt_ip=$(/sbin/ifconfig 2>/dev/null | /usr/bin/awk '
      /^feth[0-9]+:/ { iface=$1; sub(/:$/, "", iface); in_feth=1; next }
      /^[a-zA-Z0-9]+:/ { in_feth=0 }
      in_feth && $1 == "inet" { print iface"="$2 }
    ' | /usr/bin/tr '\n' ' ' | /usr/bin/sed 's/ *$//')
    echo "daemon=${run_st} boot=${boot_st} iface=${zt_ip:-none}"
    ;;
  *)
    echo "用法: $0 {start|stop|status}" >&2
    exit 2
    ;;
esac
EOF
sudo chown root:wheel "$ZT_CTL"
sudo chmod 0755 "$ZT_CTL"

echo "[2/4] 校验并写入 $SUDOERS_FILE ..."
TMP_SUDOERS=$(mktemp /tmp/local-zt-ctl.XXXXXX)
cat > "$TMP_SUDOERS" <<EOF
# 允许 ${CURRENT_USER} 无密调用受限脚本 zt-ctl（仅限 ZeroTier 启停与状态查询）
${CURRENT_USER} ALL=(root) NOPASSWD: ${ZT_CTL} start, ${ZT_CTL} stop, ${ZT_CTL} status
EOF
chmod 0440 "$TMP_SUDOERS"
sudo /usr/sbin/visudo -cf "$TMP_SUDOERS"
sudo install -o root -g wheel -m 0440 "$TMP_SUDOERS" "$SUDOERS_FILE"
rm -f "$TMP_SUDOERS"

echo "[3/4] 禁用 ZeroTier 开机自启 ..."
sudo /bin/launchctl disable system/com.zerotier.one 2>/dev/null || true

if [ -x "$TS_STATE" ] && "$TS_STATE" >/dev/null 2>&1; then
  echo "      检测到当前处于企业上下文（CORP_ONLINE），立即停止 ZeroTier ..."
  osascript -e 'quit app "ZeroTier"' >/dev/null 2>&1 || true
  sudo -n "$ZT_CTL" stop
else
  echo "      当前为非企业上下文（CORP_OFFLINE），已禁用开机自启。"
fi

echo "[4/4] 验证免密调用 ..."
sudo -n "$ZT_CTL" status
echo
echo "✓ 安装完成！现在 ts-guard 检测到企业网络/aTrust 上线时，将在 1 秒内自动停止 ZeroTier。"
