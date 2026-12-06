#!/bin/bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
DST_DIR="$HOME/Library/Application Support/clash-watchdog"
LABEL="local.proxy.clash-watchdog"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
LOG_DIR="$HOME/Library/Logs/clash-watchdog"
UID_NUM="$(id -u)"

mkdir -p "$DST_DIR/bin" "$LOG_DIR" "$HOME/Library/LaunchAgents"
cp -f "$SRC_DIR/bin/clash-watchdog" "$DST_DIR/bin/clash-watchdog"
chmod 755 "$DST_DIR/bin/clash-watchdog"
if [ ! -f "$DST_DIR/config.conf" ]; then
  cp -f "$SRC_DIR/config/config.example.conf" "$DST_DIR/config.conf"
fi

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${DST_DIR}/bin/clash-watchdog</string>
    <string>--loop</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ProcessType</key>
  <string>Background</string>
  <key>StandardOutPath</key>
  <string>${LOG_DIR}/stdout.log</string>
  <key>StandardErrorPath</key>
  <string>${LOG_DIR}/stderr.log</string>
</dict>
</plist>
EOF

launchctl bootout "gui/${UID_NUM}/${LABEL}" >/dev/null 2>&1 || true
launchctl bootstrap "gui/${UID_NUM}" "$PLIST"
launchctl kickstart -k "gui/${UID_NUM}/${LABEL}" >/dev/null 2>&1 || true
sleep 1
echo "✓ clash-watchdog 已安装并启动（${LABEL}）"
"$DST_DIR/bin/clash-watchdog" --status
