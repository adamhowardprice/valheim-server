#!/usr/bin/env bash
# Turns off SSH password login on the VPS, leaving key login only.
# Run as root on the VPS:  bash scripts/harden-ssh.sh
#
# Before running, install your key from your Mac and check that it works:
#   ssh-copy-id root@YOUR_VPS
#   ssh -o PasswordAuthentication=no root@YOUR_VPS "echo key login works"
#
# Keep your current SSH session open until you have tested a new login.
# To undo: rm /etc/ssh/sshd_config.d/00-key-only.conf && systemctl restart ssh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

AUTHORIZED_KEYS="${AUTHORIZED_KEYS:-/root/.ssh/authorized_keys}"
DROPIN=/etc/ssh/sshd_config.d/00-key-only.conf

# Refuse to continue without a key in place, since that would lock root out.
if ! grep -v '^[[:space:]]*#' "$AUTHORIZED_KEYS" 2>/dev/null \
        | grep -qE '(ssh-ed25519|ssh-rsa|ecdsa-sha2-|sk-ssh-ed25519|sk-ecdsa-sha2-)'; then
    echo "No SSH public key found in $AUTHORIZED_KEYS." >&2
    echo "Run ssh-copy-id from your Mac first. Nothing was changed." >&2
    exit 1
fi

# The name starts with 00- because sshd uses the first value it reads, and
# Ubuntu cloud images often ship a 50-cloud-init.conf that turns passwords on.
cat > "$DROPIN" <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
EOF

if ! sshd -t; then
    rm -f "$DROPIN"
    echo "sshd rejected the new settings. The change was removed and nothing was restarted." >&2
    exit 1
fi
systemctl restart ssh

echo "Effective settings:"
sshd -T | grep -E "^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin) "

cat <<'EOF'

Password login is off. From a NEW terminal on your Mac, before closing this session:

  ssh root@YOUR_VPS                              should still log in
  ssh -o PubkeyAuthentication=no root@YOUR_VPS   should say "Permission denied (publickey)"

Then change the root password with "passwd". SSH no longer accepts it, but the
hosting panel's console may.
EOF
