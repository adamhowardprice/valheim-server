#!/usr/bin/env bash
# Updates the Valheim dedicated server to the current build.
# Run as root on the VPS when the Xbox has taken a game patch and can no longer connect:
#   bash scripts/update-server.sh
#
# A game patch can break any mod. Check the BepInEx log afterwards.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

if [ -x /usr/local/bin/valheim-backup.sh ]; then
    status=0
    /usr/local/bin/valheim-backup.sh || status=$?
    # 3 means the backup was made but not uploaded to Google Drive. That is no
    # reason to hold up the update. Any other failure means there is no backup.
    if [ "$status" -eq 3 ]; then
        echo "WARNING: the backup was not fully synced to Google Drive. Updating anyway." >&2
    elif [ "$status" -ne 0 ]; then
        exit "$status"
    fi
fi

# If the download fails, the server is started again on the build it had.
stop_server_until_exit
sudo -u "$VH_USER" "$STEAMCMD_DIR/steamcmd.sh" \
    +force_install_dir "$SERVER_DIR" +login anonymous +app_update 896660 +quit
systemctl start valheim

echo "Waiting for the server to report its version..."
sleep 30
journalctl -u valheim --no-pager | grep -i "valheim version" | tail -n 1 || true

cat <<EOF

The network version above must match the one on the client's main menu.

  Mod errors:  grep -iE "error|exception" $SERVER_DIR/BepInEx/LogOutput.log | tail -n 20
  Join code:   journalctl -u valheim --no-pager | grep -i "join code" | tail -n 1
EOF
