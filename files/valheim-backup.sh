#!/usr/bin/env bash
# Archives the world WITHOUT stopping the server, so nobody is kicked and the
# crossplay join code stays the same.
# Installed to /usr/local/bin/valheim-backup.sh by scripts/install-backup.sh.
#
# The server saves the world to disk on its own (every 30 minutes by default).
# This copies the files on disk, so a backup holds the world as of the last
# save, at most about 30 minutes old. If any world file changes during the copy
# or shortly after it, a save was under way: the copy is thrown away and taken
# again.
#
# The world is the folder worlds_local/NAME. Worlds in the older format, loose
# files named NAME.db and NAME.fwl, are copied too.
#
# The archive has the same layout as before (worlds_local/...), so the restore
# steps in the README are unchanged.
#
# If scripts/install-drive-upload.sh has been run, the archive is also uploaded
# to Google Drive. Exit status: 0 all done, 1 no backup was made, 3 the backup
# was made here but the upload to Drive failed.
set -euo pipefail

SAVE_DIR="${SAVE_DIR:-/home/valheim/data}"
DEST="${DEST:-/var/backups/valheim}"
KEEP_DAYS="${KEEP_DAYS:-14}"
WORLD_NAME="${WORLD_NAME:-Lunastan}"
ATTEMPTS="${ATTEMPTS:-5}"
RETRY_WAIT="${RETRY_WAIT:-20}"
# A save writes many files. Waiting before the second check catches a save that
# was between two files while the copy was made.
SETTLE_WAIT="${SETTLE_WAIT:-10}"
DRIVE_REMOTE="${DRIVE_REMOTE:-valheim-drive}"
DRIVE_FOLDER="${DRIVE_FOLDER:-Valheim Backups}"
DRIVE_KEEP_DAYS="${DRIVE_KEEP_DAYS:-60}"

src="$SAVE_DIR/worlds_local"

# The world folder and/or loose world files, whichever exist.
world_paths() {
    find "$src" -mindepth 1 -maxdepth 1 \
        \( -type d -name "$WORLD_NAME" -o -type f -name "$WORLD_NAME.*" \) "$@"
}

# Name, size and modification time of every world file. If this is the same
# before and after the copy, no save happened in between.
snapshot() {
    world_paths -exec find {} -type f -printf '%p %s %T@\n' \; | sort
}

copy_world() {
    world_paths -exec cp -a -t "$tmp/worlds_local" {} +
}

if [ -z "$(snapshot)" ]; then
    echo "No world files for $WORLD_NAME in $src. Nothing was backed up." >&2
    exit 1
fi

mkdir -p "$DEST"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

copied=0
for attempt in $(seq 1 "$ATTEMPTS"); do
    rm -rf "$tmp/worlds_local"
    mkdir -p "$tmp/worlds_local"
    # A file that disappears during the copy also counts as a failed attempt.
    if before="$(snapshot)" && copy_world && sleep "$SETTLE_WAIT" \
            && after="$(snapshot)" && [ "$before" = "$after" ]; then
        copied=1
        break
    fi
    echo "The world changed during the copy, or the copy failed (attempt $attempt of $ATTEMPTS)." >&2
    if [ "$attempt" -lt "$ATTEMPTS" ]; then
        sleep "$RETRY_WAIT"
    fi
done
if [ "$copied" -ne 1 ]; then
    echo "Could not get a clean copy after $ATTEMPTS attempts. No backup was made." >&2
    exit 1
fi

# Written under a temporary name and renamed, so pull-backups.sh never picks up
# a half-written archive.
name="$WORLD_NAME-$(date -u +%Y%m%d-%H%M).tar.gz"
tar -czf "$DEST/.$name.partial" -C "$tmp" worlds_local
mv "$DEST/.$name.partial" "$DEST/$name"
find "$DEST" -name "$WORLD_NAME-*.tar.gz" -mtime +"$KEEP_DAYS" -delete
find "$DEST" -name ".$WORLD_NAME-*.partial" -mmin +60 -delete

echo "Backed up to $DEST/$name"

# --- Google Drive ----------------------------------------------------------
drive_failed() {
    echo "$1 The backup on this server is fine: $DEST/$name" >&2
    logger -t valheim-backup -- "$1 The backup on this server is fine: $DEST/$name" || true
    exit 3
}

if ! command -v rclone >/dev/null 2>&1; then
    echo "Google Drive upload is not set up (no rclone). Skipped."
    exit 0
fi
remotes="$(rclone listremotes)" || drive_failed "Could not read the rclone config, so nothing was uploaded to Google Drive."
if ! grep -qx -- "$DRIVE_REMOTE:" <<<"$remotes"; then
    echo "Google Drive upload is not set up (no rclone remote $DRIVE_REMOTE). Skipped."
    exit 0
fi

rclone copy "$DEST/$name" "$DRIVE_REMOTE:$DRIVE_FOLDER" \
    || drive_failed "The upload to Google Drive failed."
echo "Uploaded to $DRIVE_REMOTE:$DRIVE_FOLDER/$name"

# Only reached after a good upload, so old copies are kept while uploads fail.
# rclone moves deleted Drive files to Drive's trash by default, where they can be
# recovered for 30 days.
rclone delete --min-age "${DRIVE_KEEP_DAYS}d" --include "$WORLD_NAME-*.tar.gz" \
    "$DRIVE_REMOTE:$DRIVE_FOLDER" \
    || drive_failed "The upload to Google Drive worked, but removing old copies there failed."
