#!/usr/bin/env bash
# Sets up a vanilla Valheim dedicated server with crossplay on Ubuntu 24.04 (x86-64).
# Run as root on the VPS:  bash scripts/setup-server.sh
#
# Expects the world archive at /root/Lunastan.zip (override with WORLD_ZIP=...).
# Safe to run again: it reinstalls the server files and unit, and never overwrites
# a world that is already in the save directory.
set -euo pipefail

WORLD_NAME="${WORLD_NAME:-Lunastan}"
WORLD_ZIP="${WORLD_ZIP:-/root/${WORLD_NAME}.zip}"
SERVER_NAME="${SERVER_NAME:-Lunastan Server}"
VH_USER=valheim
VH_HOME=/home/valheim
SERVER_DIR="$VH_HOME/server"
SAVE_DIR="$VH_HOME/data"
STEAMCMD_DIR="$VH_HOME/steamcmd"
ENV_FILE=/etc/valheim.env

if [ "$(id -u)" -ne 0 ]; then
    echo "Run this script as root." >&2
    exit 1
fi
if [ "$(uname -m)" != "x86_64" ]; then
    echo "The Valheim server needs an x86-64 host. This one is $(uname -m)." >&2
    exit 1
fi

# --- Server password -------------------------------------------------------
# Valheim requires at least 5 characters, and the password must not appear in the server name.
if [ ! -f "$ENV_FILE" ]; then
    while :; do
        read -r -s -p "Choose a server password (5+ characters): " VH_PASSWORD
        echo
        if [ "${#VH_PASSWORD}" -lt 5 ]; then
            echo "Too short."
        elif printf '%s' "$SERVER_NAME" | grep -qiF -- "$VH_PASSWORD"; then
            echo "The password must not be part of the server name."
        elif printf '%s' "$VH_PASSWORD" | grep -q '[[:space:]"\\$]'; then
            echo "Avoid spaces, quotes, backslashes and dollar signs."
        else
            break
        fi
    done
    umask 077
    printf 'VH_PASSWORD=%s\n' "$VH_PASSWORD" > "$ENV_FILE"
    umask 022
    echo "Saved the password to $ENV_FILE (root only)."
else
    echo "Using the existing password in $ENV_FILE."
fi

# --- Packages --------------------------------------------------------------
# libpulse-mainloop-glib0 is required for the crossplay library to load.
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates curl unzip lib32gcc-s1 \
    libatomic1 libpulse0 libpulse-mainloop-glib0

# --- User and directories --------------------------------------------------
if ! id "$VH_USER" >/dev/null 2>&1; then
    useradd --create-home --home-dir "$VH_HOME" --shell /bin/bash "$VH_USER"
fi
install -d -o "$VH_USER" -g "$VH_USER" "$SERVER_DIR" "$SAVE_DIR/worlds_local" "$STEAMCMD_DIR"

# --- SteamCMD and the dedicated server (Steam app 896660) ------------------
if [ ! -x "$STEAMCMD_DIR/steamcmd.sh" ]; then
    sudo -u "$VH_USER" bash -c "curl -fsSL https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz | tar -xz -C '$STEAMCMD_DIR'"
fi
sudo -u "$VH_USER" "$STEAMCMD_DIR/steamcmd.sh" \
    +force_install_dir "$SERVER_DIR" +login anonymous +app_update 896660 validate +quit

if [ ! -x "$SERVER_DIR/valheim_server.x86_64" ]; then
    echo "The server binary is missing after the download. Check the SteamCMD output above." >&2
    exit 1
fi

# --- World import ----------------------------------------------------------
WORLD_DIR="$SAVE_DIR/worlds_local/$WORLD_NAME"
if [ -d "$WORLD_DIR" ] && [ -n "$(ls -A "$WORLD_DIR" 2>/dev/null)" ]; then
    echo "A world already exists at $WORLD_DIR. Leaving it untouched."
elif [ -f "$WORLD_ZIP" ]; then
    tmp="$(mktemp -d)"
    # Archives made by Windows PowerShell use backslashes in paths. unzip usually
    # converts them and exits with a warning status, so the status is not checked.
    unzip -q -o "$WORLD_ZIP" -d "$tmp" || true
    # If unzip left backslashes in the file names, turn them into real folders.
    find "$tmp" -depth -name '*\\*' | while IFS= read -r f; do
        new="${f//\\//}"
        mkdir -p "$(dirname "$new")"
        mv "$f" "$new"
    done
    src="$(find "$tmp" -type d -name "$WORLD_NAME" | head -n 1)"
    if [ -z "$src" ]; then
        echo "Could not find a '$WORLD_NAME' folder inside $WORLD_ZIP." >&2
        rm -rf "$tmp"
        exit 1
    fi
    mkdir -p "$WORLD_DIR"
    cp -a "$src/." "$WORLD_DIR/"
    rm -rf "$tmp"
    chown -R "$VH_USER:$VH_USER" "$SAVE_DIR"
    echo "Imported $(find "$WORLD_DIR" -type f | wc -l) world files into $WORLD_DIR."
else
    echo "WARNING: $WORLD_ZIP was not found. The server would create a NEW empty world named $WORLD_NAME." >&2
    echo "Copy the archive to $WORLD_ZIP and run this script again before starting the server." >&2
    NO_WORLD=1
fi

# A world restored by hand (for example from a .tar.gz backup) may be owned by root.
chown -R "$VH_USER:$VH_USER" "$SAVE_DIR"

# --- systemd unit ----------------------------------------------------------
# SIGINT makes the server save the world before it exits.
cat > /etc/systemd/system/valheim.service <<EOF
[Unit]
Description=Valheim dedicated server ($WORLD_NAME)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$VH_USER
WorkingDirectory=$SERVER_DIR
EnvironmentFile=$ENV_FILE
Environment=LD_LIBRARY_PATH=$SERVER_DIR/linux64
Environment=SteamAppId=892970
ExecStart=$SERVER_DIR/valheim_server.x86_64 -nographics -batchmode \\
    -name "$SERVER_NAME" -port 2456 -world "$WORLD_NAME" -password "\${VH_PASSWORD}" \\
    -public 0 -savedir "$SAVE_DIR" -crossplay
KillSignal=SIGINT
TimeoutStopSec=120
Restart=on-failure
RestartSec=15

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload

# --- Firewall --------------------------------------------------------------
# Adds the game ports only if ufw is already on. It does not turn ufw on,
# so it cannot lock you out of SSH.
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
    ufw allow 2456:2458/udp
fi

# --- Start -----------------------------------------------------------------
if [ "${NO_WORLD:-0}" = "1" ]; then
    echo "Not starting the server, because the world archive is missing."
    exit 1
fi

systemctl enable valheim.service
systemctl restart valheim.service

cat <<EOF

The server is starting. The first boot takes a few minutes.

  Follow the log:      journalctl -u valheim -f
  Find the join code:  journalctl -u valheim | grep -i "join code"
  Check the version:   journalctl -u valheim | grep -i "valheim version"
  Stop (saves first):  systemctl stop valheim
  Update the server:   systemctl stop valheim && sudo -u $VH_USER $STEAMCMD_DIR/steamcmd.sh \\
                         +force_install_dir $SERVER_DIR +login anonymous +app_update 896660 +quit \\
                         && systemctl start valheim

The server does not update itself. The join code can change on each restart.
If Hostinger's panel firewall is on, also allow UDP 2456-2458 there.
EOF
