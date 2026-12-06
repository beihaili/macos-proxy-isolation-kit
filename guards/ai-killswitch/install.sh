#!/bin/bash
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd -P)"
DEST="$HOME/Library/Application Support/ai-killswitch"
LABEL="local.proxy.ai-killswitch"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
LOG_DIR="$HOME/Library/Logs/ai-killswitch"
UID_NUM="$(id -u)"

mkdir -p "$DEST/bin" "$LOG_DIR" "$HOME/Library/LaunchAgents"
cp "$SRC/bin/ai-killswitch" "$DEST/bin/ai-killswitch"
chmod +x "$DEST/bin/ai-killswitch"
if [ ! -f "$DEST/config.conf" ]; then
  cp "$SRC/config/config.example.conf" "$DEST/config.conf"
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
    <string>${DEST}/bin/ai-killswitch</string>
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
echo "✓ ai-killswitch 已安装并启动（${LABEL}）"
"$DEST/bin/ai-killswitch" --status
