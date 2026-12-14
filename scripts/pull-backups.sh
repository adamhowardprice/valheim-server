#!/usr/bin/env bash
# Copies the world backups from the VPS to this Mac.
# Run on your Mac, not on the VPS:  bash scripts/pull-backups.sh
# scripts/install-mac-backup-pull.sh runs this every day on its own.
#
# Backups are only added here, never deleted, so old ones stay on the Mac after
# the VPS drops them at 14 days.
set -euo pipefail

VPS="${VPS:-root@lunastan.playermap.cloud}"
DEST="${DEST:-$HOME/Backups/valheim}"

mkdir -p "$DEST"
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) Pulling backups from $VPS"
# BatchMode makes ssh fail instead of waiting for a password nobody will type
# when this runs in the background.
rsync -av --exclude '.*.partial' \
    -e "ssh -o BatchMode=yes -o ConnectTimeout=20" \
    "$VPS:/var/backups/valheim/" "$DEST/"

# Warn if the newest backup is old: the VPS job may have stopped working.
newest="$(find "$DEST" -name '*.tar.gz' -mtime -2 | head -n 1)"
if [ -z "$newest" ]; then
    echo "WARNING: no backup newer than 2 days in $DEST. Check the backup job on the VPS." >&2
    exit 2
fi
echo "Backups are in $DEST"
