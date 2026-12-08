#!/usr/bin/env bash
# Puts the ValheimOne map online over HTTPS with Caddy.
# Run as root on the VPS:  bash scripts/install-map-proxy.sh lunastan.playermap.cloud
#
# Before running, the hostname must have a DNS A record pointing at this VPS.
# Caddy obtains and renews the certificate on its own.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

MAP_HOST="${1:-${MAP_HOST:-}}"
if [ -z "$MAP_HOST" ]; then
    echo "Usage: bash scripts/install-map-proxy.sh <hostname>" >&2
    exit 1
fi
if ! getent hosts "$MAP_HOST" >/dev/null; then
    echo "$MAP_HOST does not resolve yet. Add the DNS A record and wait for it." >&2
    exit 1
fi
if [ ! -f "$VALHEIMONE_CFG" ]; then
    echo "ValheimOne is not set up. Run scripts/install-valheimone.sh first." >&2
    exit 1
fi

relay_key="$(cfg_get "$VALHEIMONE_CFG" LiveMap RelayKey)"
if [ -z "$relay_key" ]; then
    echo "RelayKey is empty in $VALHEIMONE_CFG. Run scripts/install-valheimone.sh first." >&2
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get install -y caddy

# The rendered Caddyfile contains the relay key, so it is readable by root and caddy only.
umask 027
sed -e "s|{{MAP_HOST}}|$MAP_HOST|g" -e "s|{{RELAY_KEY}}|$relay_key|g" \
    "$REPO_DIR/files/Caddyfile.template" > /etc/caddy/Caddyfile
umask 022
chown root:caddy /etc/caddy/Caddyfile
chmod 640 /etc/caddy/Caddyfile
systemctl enable caddy
systemctl restart caddy

# Adds the web ports only if ufw is already on. It does not turn ufw on.
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
    ufw allow 80,443/tcp
fi

cat <<EOF

Caddy is serving https://$MAP_HOST

  Certificate:  journalctl -u caddy --no-pager | grep -iE "certificate obtained|error" | tail -n 5
  Friends link: https://$MAP_HOST/?token=SHARE_TOKEN
  Admin link:   https://$MAP_HOST/?token=ACCESS_TOKEN

Read the tokens with:
  grep -E "^(ShareToken|AccessToken) " $VALHEIMONE_CFG
If Hostinger's panel firewall is on, allow TCP 80 and 443 there too.
EOF
