#!/bin/bash
set -euo pipefail

LABEL="local.proxy.ai-killswitch"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
launchctl bootout "gui/$(id -u)/${LABEL}" >/dev/null 2>&1 || true
rm -f "$PLIST"
echo "✓ 已停止并卸载 ${LABEL}"
echo "如需连带删除配置和日志：rm -rf \"$HOME/Library/Application Support/ai-killswitch\" \"$HOME/Library/Logs/ai-killswitch\""
