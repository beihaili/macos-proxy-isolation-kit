#!/bin/bash
# uninstall.sh —— 卸载 ts-guard
set -u

LABEL="local.proxy.ts-guard"
UID_N=$(id -u)
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
DEST="$HOME/Library/Application Support/ts-guard"

launchctl bootout "gui/${UID_N}/${LABEL}" 2>/dev/null && echo "已停止 ${LABEL}" || echo "${LABEL} 未在运行"
rm -f "$PLIST" && echo "已删除 ${PLIST}"
echo "保留配置与日志：${DEST}"

if [ -f "$DEST/stopped-by-guard" ]; then
  /Applications/Tailscale.app/Contents/MacOS/Tailscale up >/dev/null 2>&1 \
    && echo "已恢复 Tailscale" || echo "恢复 Tailscale 失败，请按需手动执行 tailscale up"
  rm -f "$DEST/stopped-by-guard"
fi
