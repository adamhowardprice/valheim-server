#!/usr/bin/env bash
# Sets up automatic deploys: after every merge to main, the GitHub Action in
# .github/workflows/deploy.yml runs valheim-deploy on this VPS (see scripts/deploy.sh).
# Run as root on the VPS:  bash scripts/install-deploy.sh lunastan.playermap.cloud
#
# /root/valheim-server must be a git clone of the GitHub repo. If it is a copy,
# replace it first (your old copy is kept):
#   mv /root/valheim-server /root/valheim-server.old
#   git clone https://github.com/adamhowardprice/valheim-server /root/valheim-server
#
# This makes a new SSH key for GitHub. On this VPS it can only run
# valheim-deploy: no shell, no file copy, no port forwarding.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

HOST="${1:-}"
if [ -z "$HOST" ]; then
    echo "Usage: bash scripts/install-deploy.sh <hostname GitHub uses to reach this VPS>" >&2
    exit 1
fi
REPO=/root/valheim-server
KEY_DIR=/root/.valheim-deploy
MARK=valheim-deploy-github

if ! git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
    echo "$REPO is not a git clone. See the top of this script for how to replace it." >&2
    exit 1
fi
origin="$(git -C "$REPO" remote get-url origin)"
case "$origin" in
    https://github.com/*) ;;
    *) echo "origin is $origin; it must be an https://github.com/ URL so the VPS can fetch without a key." >&2
       exit 1 ;;
esac
slug="${origin#https://github.com/}"; slug="${slug%.git}"

install -m 755 "$REPO/scripts/deploy.sh" /usr/local/sbin/valheim-deploy

install -m 700 -d "$KEY_DIR"
if [ ! -f "$KEY_DIR/id_ed25519.pub" ]; then
    ssh-keygen -q -t ed25519 -N "" -C "$MARK" -f "$KEY_DIR/id_ed25519"
fi
# The key is locked to one command. "restrict" turns off everything else.
line="restrict,command=\"/usr/local/sbin/valheim-deploy\" $(cat "$KEY_DIR/id_ed25519.pub")"
install -m 700 -d /root/.ssh
touch /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
grep -v " $MARK\$" /root/.ssh/authorized_keys > /root/.ssh/authorized_keys.new || true
printf '%s\n' "$line" >> /root/.ssh/authorized_keys.new
mv /root/.ssh/authorized_keys.new /root/.ssh/authorized_keys

# This VPS's own host key, so the Action can check it is talking to this VPS.
printf '%s %s\n' "$HOST" "$(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)" > "$KEY_DIR/known_hosts"

cat <<EOF

The deploy key is installed. Now give GitHub the key, from your Mac, where gh
is signed in. Replace "valheim" with your ssh alias for this VPS if it differs:

  gh api -X PUT repos/$slug/environments/production >/dev/null
  ssh valheim 'cat $KEY_DIR/id_ed25519'  | gh secret set DEPLOY_SSH_KEY     --env production -R $slug
  ssh valheim 'cat $KEY_DIR/known_hosts' | gh secret set DEPLOY_KNOWN_HOSTS --env production -R $slug
  printf '%s' '$HOST'                    | gh secret set DEPLOY_HOST        --env production -R $slug
  ssh valheim 'rm $KEY_DIR/id_ed25519'

Then try it: GitHub > Actions > Deploy to VPS > Run workflow.
Deploy log on this VPS: journalctl -t valheim-deploy
To turn deploys off: delete the "$MARK" line in /root/.ssh/authorized_keys.
EOF
