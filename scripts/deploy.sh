#!/usr/bin/env bash
# Brings /root/valheim-server up to a commit on GitHub's main and applies the
# parts that are safe to apply unattended. Installed as /usr/local/sbin/valheim-deploy
# by scripts/install-deploy.sh, and run by the GitHub Action over SSH.
#
#   valheim-deploy            deploys the newest main
#   valheim-deploy <SHA>      deploys that commit, if it is on main
#
# Applied automatically, only when their files changed:
#   - the backup job (files/valheim-backup.sh, files/valheim-backup.cron)
#   - the game server's umask drop-in (files/valheim-umask.conf), without a restart
#   - the map's Caddyfile, once install-map-proxy.sh has been run
#   - this deploy script itself
# Never automatic: anything that stops the game server, installs packages or
# asks questions. Those scripts are listed in the summary to run by hand.
#
# The summary goes back to GitHub, whose logs are public, so it holds no
# paths' contents, tokens or command output. Details: journalctl -t valheim-deploy
set -euo pipefail

REPO=/root/valheim-server
BRANCH=main

# Summary lines go to GitHub and the journal; everything else to the journal only.
exec 3>&1 1> >(logger -t valheim-deploy) 2>&1
say() { printf '%s\n' "$*" >&3; logger -t valheim-deploy -- "$*"; }
trap 'status=$?; [ $status -eq 0 ] || say "Deploy failed (exit $status). Details on the VPS: journalctl -t valheim-deploy"' EXIT

# Over SSH the requested commit arrives as the command. Anything but a full
# commit hash is ignored.
want="${1:-${SSH_ORIGINAL_COMMAND:-}}"
[[ "$want" =~ ^[0-9a-f]{40}$ ]] || want=""

exec 9>/run/valheim-deploy.lock
flock -w 300 9

cd "$REPO"
git fetch --quiet origin "$BRANCH"
target="$(git rev-parse "origin/$BRANCH")"
if [ -n "$want" ]; then
    if ! git merge-base --is-ancestor "$want" "$target"; then
        say "Commit ${want:0:7} is not on $BRANCH. Nothing deployed."
        exit 1
    fi
    target="$want"
fi
old="$(git rev-parse HEAD)"
if [ "$old" = "$target" ]; then
    say "Already at ${target:0:7}. Nothing to do."
    exit 0
fi
if git merge-base --is-ancestor "$target" "$old"; then
    say "The VPS is already at a newer commit (${old:0:7}). Nothing deployed."
    exit 0
fi

# Local edits on the VPS are kept in a stash rather than lost.
if [ -n "$(git status --porcelain)" ]; then
    git stash push --include-untracked -m "valheim-deploy $(date -u +%FT%TZ)"
    say "Local changes on the VPS were stashed (git stash list)."
fi
git checkout --quiet --detach "$target"
say "Checked out ${target:0:7} (was ${old:0:7})."

changed="$(git diff --name-only "$old" "$target")"
changed_any() { grep -qxE "$1" <<<"$changed"; }

source "$REPO/scripts/lib.sh"

if changed_any 'files/valheim-backup\.(sh|cron)'; then
    install -m 755 "$REPO/files/valheim-backup.sh" /usr/local/bin/valheim-backup.sh
    install -m 644 "$REPO/files/valheim-backup.cron" /etc/cron.d/valheim-backup
    say "Backup job updated."
fi

if changed_any 'files/Caddyfile\.template|scripts/lib\.sh'; then
    if declare -F render_caddyfile >/dev/null && [ -f "${MAP_PROXY_CONF:-/nonexistent}" ]; then
        render_caddyfile
        systemctl reload caddy
        say "Map Caddyfile updated and Caddy reloaded."
    else
        say "Caddyfile template changed. Run by hand: bash scripts/install-map-proxy.sh <hostname>"
    fi
fi

if changed_any 'files/valheim-umask\.conf'; then
    install -D -m 644 "$REPO/files/valheim-umask.conf" /etc/systemd/system/valheim.service.d/umask.conf
    systemctl daemon-reload
    # Takes effect at the next server restart; until then, fix the current file.
    [ -f "$VALHEIMONE_CFG" ] && chmod 600 "$VALHEIMONE_CFG"
    say "Game server umask updated (applies from its next restart)."
fi

if changed_any 'scripts/deploy\.sh'; then
    install -m 755 "$REPO/scripts/deploy.sh" /usr/local/sbin/valheim-deploy
    say "Deploy script updated."
fi

# Install scripts that changed and are not applied above.
manual="$(grep -E '^scripts/(install-|setup-|harden-|update-)[^/]*\.sh$' <<<"$changed" | grep -v '^scripts/install-deploy\.sh$' || true)"
if [ -n "$manual" ]; then
    say "Changed, not run automatically (run by hand if needed):"
    while read -r f; do say "  bash $f"; done <<<"$manual"
fi
say "Done. The game server was not restarted."
