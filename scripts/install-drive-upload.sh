#!/usr/bin/env bash
# Makes the VPS upload every world backup to your Google Drive.
# Run as root on the VPS, after install-backup.sh:  bash scripts/install-drive-upload.sh
#
# It installs rclone and adds an rclone remote named "valheim-drive". Once that
# remote exists, valheim-backup.sh uploads each new backup by itself.
#
# Do these two steps first. They need a browser, which the VPS does not have.
#
# 1. Make your own Google client ID (free, once). rclone's built-in one is being
#    retired during 2026. Use Google's "Personal" mode: it needs no domain, no
#    branding or verification, and its sign-in does not expire after 7 days.
#      - Signed in as the Google account whose Drive you want to use, open
#        https://console.cloud.google.com/auth/overview/personal
#      - Let it create a new project (an existing "External" one cannot be
#        switched to Personal). Choose the application type "Desktop app".
#      - Copy the client ID and secret. The secret is shown only once.
#      - In that same project, enable the "Google Drive API":
#        https://console.cloud.google.com/apis/library/drive.googleapis.com
#
# 2. On your Mac, sign in and get a token:
#      brew install rclone
#      rclone authorize "drive" "CLIENT_ID" "CLIENT_SECRET" --drive-scope drive.file
#    Keep "--drive-scope drive.file". It limits the token to files rclone creates;
#    without it, the token can read and delete everything in your Drive.
#    Copy the one line of JSON that it prints, from { to }.
#
# This script then asks for the client ID, the client secret and the token. The
# secret and the token are not shown as you paste them. They are stored only in
# /root/.config/rclone/rclone.conf, which only root can read.
#
# Safe to run again: it asks before replacing the remote, and changes nothing
# unless a test upload works.
#
# Undo:  rclone config delete valheim-drive
#        Then remove the app's access at https://myaccount.google.com/connections
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

# These match the defaults in files/valheim-backup.sh.
REMOTE=valheim-drive
FOLDER="Valheim Backups"
CONF="${RCLONE_CONF:-/root/.config/rclone/rclone.conf}"

if ! command -v rclone >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y rclone
fi

if [ -f "$CONF" ] && rclone --config "$CONF" listremotes | grep -x "$REMOTE:" >/dev/null; then
    read -r -p "The remote $REMOTE already exists. Replace it? [y/N] " answer
    case "$answer" in
        y|Y|yes) ;;
        *) echo "Left as it was."; exit 0 ;;
    esac
fi

read -r -p "Google client ID: " client_id
read -r -s -p "Google client secret (not shown): " client_secret
echo
read -r -s -p "Token from 'rclone authorize' (not shown): " token
echo
if [ -z "$client_id" ] || [ -z "$client_secret" ]; then
    echo "The client ID and secret are both needed. Nothing was changed." >&2
    exit 1
fi
case "$token" in
    "{"*'"refresh_token"'*"}") ;;
    *)
        echo "That is not a full token. Paste the whole line, from { to }. Nothing was changed." >&2
        exit 1 ;;
esac

# The new remote is built and tested in a private copy of the config. The real
# config is only replaced if the test works. The secrets are written by the
# shell itself and not passed to "rclone config create", because any user on the
# VPS can read the arguments of a running command.
umask 077
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
new="$tmp/rclone.conf"
if [ -f "$CONF" ]; then
    cat "$CONF" > "$new"
    rclone --config "$new" config delete "$REMOTE"
else
    : > "$new"
fi
printf '\n[%s]\ntype = drive\nclient_id = %s\nclient_secret = %s\nscope = drive.file\ntoken = %s\n' \
    "$REMOTE" "$client_id" "$client_secret" "$token" >> "$new"
unset client_secret token

echo "Testing an upload to \"$FOLDER\" in Google Drive..."
test_name="upload-test-$(date -u +%Y%m%d-%H%M%S).txt"
echo "Test file from install-drive-upload.sh. Safe to delete." > "$tmp/$test_name"
if ! rclone --config "$new" copy "$tmp/$test_name" "$REMOTE:$FOLDER" \
        || ! rclone --config "$new" lsf "$REMOTE:$FOLDER" | grep -x "$test_name" >/dev/null \
        || ! rclone --config "$new" deletefile "$REMOTE:$FOLDER/$test_name"; then
    echo "The test failed, so nothing was changed. See the rclone error above." >&2
    exit 1
fi

mkdir -p "$(dirname "$CONF")"
install -m 600 "$new" "$CONF"

cat <<EOF

It works. Each backup is now uploaded to "$FOLDER" in your Google Drive.

  Back up and upload now:  /usr/local/bin/valheim-backup.sh
  List the Drive copies:   rclone ls "$REMOTE:$FOLDER"
  Upload failures:         journalctl -t valheim-backup --no-pager | tail -n 20
EOF
if ! grep -q DRIVE_REMOTE /usr/local/bin/valheim-backup.sh 2>/dev/null; then
    echo
    echo "The installed backup script is missing or too old to upload. Run: bash scripts/install-backup.sh"
fi
