#!/usr/bin/env bash
# Installs the nightly world backup.
# Run as root on the VPS:  bash scripts/install-backup.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

install -m 755 "$REPO_DIR/files/valheim-backup.sh" /usr/local/bin/valheim-backup.sh
install -m 644 "$REPO_DIR/files/valheim-backup.cron" /etc/cron.d/valheim-backup

cat <<EOF
The backup runs every day at 10:00 UTC and keeps 14 days in /var/backups/valheim.
It copies the last saved world without stopping the server, so nobody is kicked.

  Run one now:  /usr/local/bin/valheim-backup.sh && ls -lh /var/backups/valheim

The archives stay on this VPS. To copy them to your Mac every day, run this on the Mac:
  bash scripts/install-mac-backup-pull.sh
To also upload each one to Google Drive, run this here:
  bash scripts/install-drive-upload.sh
EOF
