#!/usr/bin/env bash
# Installs the BepInEx mod loader on the server and switches it on.
# Run as root on the VPS, after setup-server.sh:  bash scripts/install-bepinex.sh
#
# BepInEx is switched on by a systemd drop-in. To go back to a vanilla server,
# delete /etc/systemd/system/valheim.service.d/bepinex.conf, then run
# "systemctl daemon-reload && systemctl restart valheim".
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

BEPINEX_VERSION="${BEPINEX_VERSION:-5.4.2360}"

# If any step below fails, the server is started again as it was. The BepInEx
# switch (the systemd drop-in) is installed last, so a failure before it leaves
# the server vanilla.
stop_server_until_exit

tmp="$(mktemp -d)"
curl -fsSL -o "$tmp/bepinex.zip" \
    "https://thunderstore.io/package/download/denikson/BepInExPack_Valheim/${BEPINEX_VERSION}/"
unzip -qo "$tmp/bepinex.zip" "BepInExPack_Valheim/*" -d "$tmp"
cp -R "$tmp/BepInExPack_Valheim/." "$SERVER_DIR/"
rm -rf "$tmp"

mkdir -p "$PLUGINS_DIR"
chown -R "$VH_USER:$VH_USER" "$SERVER_DIR"

install -D -m 644 "$REPO_DIR/files/bepinex.conf" \
    /etc/systemd/system/valheim.service.d/bepinex.conf
systemctl daemon-reload
systemctl start valheim

cat <<EOF

BepInEx $BEPINEX_VERSION is installed and the server is starting.

  Loader log:  tail -n 30 $SERVER_DIR/BepInEx/LogOutput.log
  Join code:   journalctl -u valheim --no-pager | grep -i "join code" | tail -n 1

Join from the Xbox before adding any mod, so a later problem can only come from a mod.
EOF
