#!/bin/bash
# uninstall-zt-ctl.command —— 卸载 ZeroTier 免密控权助手
set -euo pipefail

ZT_CTL="/usr/local/libexec/zt-ctl"
SUDOERS_FILE="/etc/sudoers.d/local-zt-ctl"

echo "=============================================================="
echo " 卸载 ZeroTier 控权助手 (zt-ctl)"
echo "=============================================================="
sudo -v

sudo rm -f "$SUDOERS_FILE" "$ZT_CTL"
echo "✓ 已删除 $SUDOERS_FILE 与 $ZT_CTL"

printf "是否重新开启 com.zerotier.one 开机自启？(y/N): "
read -r ans
if [ "${ans:-}" = "y" ] || [ "${ans:-}" = "Y" ]; then
  sudo /bin/launchctl enable system/com.zerotier.one 2>/dev/null || true
  echo "✓ 已重新允许 com.zerotier.one 开机自启"
else
  echo "保持 com.zerotier.one 禁用开机自启。"
fi
