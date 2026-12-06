#!/bin/bash
set -u

UID_NUM="$(id -u)"
LABEL="local.proxy.clash-watchdog"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
launchctl bootout "gui/${UID_NUM}/${LABEL}" >/dev/null 2>&1 || true
rm -f "$PLIST"
echo "✓ 已卸载 ${LABEL}（日志仍保留在 ~/Library/Logs/clash-watchdog/）"
