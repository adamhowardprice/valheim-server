#!/usr/bin/env bash
# Installs the ValheimOne plugin (live web map) and applies this server's settings.
# Run as root on the VPS, after install-bepinex.sh:  bash scripts/install-valheimone.sh
#
# Safe to run again. Existing tokens are kept; they are only generated when empty.
# The map listens on 127.0.0.1:8790 only. install-map-proxy.sh puts it online.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

VALHEIMONE_VERSION="${VALHEIMONE_VERSION:-0.13.32}"

if [ ! -d "$SERVER_DIR/BepInEx/core" ]; then
    echo "BepInEx is not installed. Run scripts/install-bepinex.sh first." >&2
    exit 1
fi

# If any step below fails, the server is started again. If this server's settings
# were never applied (a first install, or a retry after one that failed), the
# plugin is disabled first, so the map never runs on the plugin's default settings.
had_config=0
[ -f "$VALHEIMONE_CFG" ] && [ ! -f "$PLUGINS_DIR/ValheimOne.dll.disabled" ] && had_config=1
settings_applied=0
on_failure() {
    if [ "$had_config" -eq 0 ] && [ "$settings_applied" -eq 0 ] \
            && [ -f "$PLUGINS_DIR/ValheimOne.dll" ]; then
        mv "$PLUGINS_DIR/ValheimOne.dll" "$PLUGINS_DIR/ValheimOne.dll.disabled"
        echo "ValheimOne was disabled (renamed to ValheimOne.dll.disabled) because its settings were not applied." >&2
        echo "Fix the problem above and run this script again." >&2
    fi
}
stop_server_until_exit

tmp="$(mktemp -d)"
curl -fsSL -o "$tmp/valheimone.zip" \
    "https://thunderstore.io/package/download/HumanGenome/ValheimOne/${VALHEIMONE_VERSION}/"
unzip -qo "$tmp/valheimone.zip" -d "$tmp/valheimone" || true
dll="$(find "$tmp/valheimone" -name ValheimOne.dll | head -n 1)"
if [ -z "$dll" ]; then
    echo "ValheimOne.dll was not found in the downloaded package." >&2
    rm -rf "$tmp"
    exit 1
fi
install -D -o "$VH_USER" -g "$VH_USER" -m 644 "$dll" "$PLUGINS_DIR/ValheimOne.dll"
rm -rf "$tmp"

# The plugin writes its config on first start. Start once and wait for it.
if [ ! -f "$VALHEIMONE_CFG" ]; then
    systemctl start valheim
    echo "Waiting for ValheimOne to create its config..."
    for _ in $(seq 1 60); do
        [ -f "$VALHEIMONE_CFG" ] && break
        sleep 5
    done
    systemctl stop valheim
    if [ ! -f "$VALHEIMONE_CFG" ]; then
        echo "No config appeared at $VALHEIMONE_CFG. Check $SERVER_DIR/BepInEx/LogOutput.log." >&2
        exit 1
    fi
fi

# Settings for this server. The README explains each one.
cfg_set "$VALHEIMONE_CFG" LiveMap Enabled true
cfg_set "$VALHEIMONE_CFG" LiveMap BindIp 127.0.0.1
cfg_set "$VALHEIMONE_CFG" LiveMap PublicView false
cfg_set "$VALHEIMONE_CFG" LiveMap StatusPublic false
cfg_set "$VALHEIMONE_CFG" LiveMap EntityLayer true
cfg_set "$VALHEIMONE_CFG" LiveMap FogMode explored
cfg_set "$VALHEIMONE_CFG" LiveMap SharedFog true
cfg_set "$VALHEIMONE_CFG" Server EnforceMod false

# Tokens are secrets. They live only in the config on the VPS, never in this repo.
for key in AccessToken RelayKey ShareToken; do
    if [ -z "$(cfg_get "$VALHEIMONE_CFG" LiveMap "$key")" ]; then
        cfg_set "$VALHEIMONE_CFG" LiveMap "$key" "$(openssl rand -hex 24)"
        echo "Generated a new $key."
    fi
done

settings_applied=1

# The config holds the map tokens, so only the game server's user can read it.
# The plugin rewrites it on every start, so the service's umask keeps it private.
chown "$VH_USER:$VH_USER" "$VALHEIMONE_CFG"
chmod 600 "$VALHEIMONE_CFG"
install -D -m 644 "$REPO_DIR/files/valheim-umask.conf" /etc/systemd/system/valheim.service.d/umask.conf
systemctl daemon-reload
rm -f "$PLUGINS_DIR/ValheimOne.dll.disabled"
systemctl start valheim

cat <<EOF

ValheimOne $VALHEIMONE_VERSION is installed and the server is starting.

  Plugin log:  grep -iE "valheimone|error|exception" $SERVER_DIR/BepInEx/LogOutput.log | tail -n 20
  Join code:   journalctl -u valheim --no-pager | grep -i "join code" | tail -n 1

The map is reachable only from the VPS itself until you run scripts/install-map-proxy.sh.
To view it privately from your Mac:
  ssh -N -L 8790:localhost:8790 root@YOUR_VPS
  then open http://127.0.0.1:8790/?token=ACCESS_TOKEN
EOF
