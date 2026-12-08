#!/usr/bin/env bash
# Copies the world backups from the VPS to this Mac.
# Run on your Mac, not on the VPS:  bash scripts/pull-backups.sh
set -euo pipefail

VPS="${VPS:-root@lunastan.playermap.cloud}"
DEST="${DEST:-$HOME/Backups/valheim}"

mkdir -p "$DEST"
rsync -av "$VPS:/var/backups/valheim/" "$DEST/"
echo "Backups are in $DEST"
