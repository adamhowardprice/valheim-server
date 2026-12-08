#!/usr/bin/env bash
# Stops the server (which saves the world), archives it, and starts the server again.
# Installed to /usr/local/bin/valheim-backup.sh by scripts/install-backup.sh.
set -euo pipefail
dest=/var/backups/valheim
mkdir -p "$dest"
trap 'systemctl start valheim' EXIT
systemctl stop valheim
tar -czf "$dest/Lunastan-$(date -u +%Y%m%d-%H%M).tar.gz" -C /home/valheim/data worlds_local
find "$dest" -name 'Lunastan-*.tar.gz' -mtime +14 -delete
