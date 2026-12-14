#!/usr/bin/env bash
# Makes your Mac copy the world backups from the VPS every day, on its own.
# Run on your Mac, not on the VPS:  bash scripts/install-mac-backup-pull.sh
#
# It adds a launchd job that runs scripts/pull-backups.sh at 12:00 local time
# (the VPS backup runs at 10:00 UTC, before that in every US time zone). If the
# Mac is asleep at noon, the job runs when it wakes. If the Mac is off, that day
# is skipped and the next run catches up, since the VPS keeps 14 days.
#
# SSH must log in without a prompt. Check first:
#   ssh -o BatchMode=yes root@lunastan.playermap.cloud true && echo ok
# If your key has a passphrase, store it in the macOS keychain once:
#   ssh-add --apple-use-keychain ~/.ssh/id_ed25519
# and add to ~/.ssh/config under "Host *":
#   UseKeychain yes
#   AddKeysToAgent yes
#
# Run a pull now:   launchctl kickstart gui/$(id -u)/cloud.playermap.valheim-pull-backups
# Log:              ~/Library/Logs/valheim-pull-backups.log
# Undo:             launchctl bootout gui/$(id -u)/cloud.playermap.valheim-pull-backups && rm ~/Library/LaunchAgents/cloud.playermap.valheim-pull-backups.plist
set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Run this on your Mac, not on the VPS." >&2
    exit 1
fi

LABEL=cloud.playermap.valheim-pull-backups
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pull-backups.sh"
PLIST="$HOME/Library/LaunchAgents/cloud.playermap.valheim-pull-backups.plist"
LOG="$HOME/Library/Logs/valheim-pull-backups.log"
HOUR="${HOUR:-12}"

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$SCRIPT</string>
    </array>
    <key>StartCalendarInterval</key>
    <dict>
        <key>Hour</key>
        <integer>$HOUR</integer>
        <key>Minute</key>
        <integer>0</integer>
    </dict>
    <key>StandardOutPath</key>
    <string>$LOG</string>
    <key>StandardErrorPath</key>
    <string>$LOG</string>
</dict>
</plist>
PLIST
plutil -lint "$PLIST" >/dev/null

# Reload, in case an older copy of the job is already loaded.
launchctl bootout "gui/$(id -u)/cloud.playermap.valheim-pull-backups" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo "Installed. The Mac will pull backups every day at $HOUR:00."
echo "Running one pull now to check that it works..."
launchctl kickstart "gui/$(id -u)/cloud.playermap.valheim-pull-backups"
sleep 15
tail -n 20 "$LOG"
