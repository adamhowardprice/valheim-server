#!/usr/bin/env bash
# Shared settings and helpers. Sourced by the other scripts; not run directly.

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

VH_USER=valheim
VH_HOME=/home/valheim
SERVER_DIR="$VH_HOME/server"
SAVE_DIR="$VH_HOME/data"
STEAMCMD_DIR="$VH_HOME/steamcmd"
PLUGINS_DIR="$SERVER_DIR/BepInEx/plugins"
VALHEIMONE_CFG="$SERVER_DIR/BepInEx/config/valheimone.cfg"

require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "Run this script as root on the VPS." >&2
        exit 1
    fi
}

# stop_server_until_exit
# Stops the game server and makes sure it is running again when the script
# exits, whether the script finished or failed part way. Without this, a failed
# download or config edit after "systemctl stop" would leave the server off.
# A script can define on_failure() to undo a half-done step before the restart.
stop_server_until_exit() {
    trap '_restart_server_on_exit $?' EXIT
    systemctl stop valheim
}

_restart_server_on_exit() {
    local status="$1"
    if [ "$status" -ne 0 ]; then
        echo "The script failed (exit status $status)." >&2
        if declare -F on_failure >/dev/null; then
            on_failure || true
        fi
    fi
    if ! systemctl is-active --quiet valheim; then
        echo "Starting valheim again." >&2
        systemctl start valheim \
            || echo "valheim did not start. Check: journalctl -u valheim --no-pager -n 50" >&2
    fi
}

# cfg_set FILE SECTION KEY VALUE
# Sets "KEY = VALUE" inside [SECTION] of a BepInEx config file. Many sections
# share key names such as "Enabled", so the edit is limited to one section.
cfg_set() {
    local file="$1" section="$2" key="$3" value="$4"
    if ! awk -v s="[$section]" -v k="$key" '
            $0 == s { inside = 1; next }
            /^\[/   { inside = 0 }
            inside && index($0, k " =") == 1 { found = 1 }
            END { exit found ? 0 : 1 }' "$file"; then
        echo "cfg_set: no key '$key' in section [$section] of $file" >&2
        return 1
    fi
    awk -v s="[$section]" -v k="$key" -v v="$value" '
        $0 == s { inside = 1; print; next }
        /^\[/   { inside = 0 }
        inside && index($0, k " =") == 1 { print k " = " v; next }
        { print }' "$file" > "$file.tmp"
    cat "$file.tmp" > "$file"
    rm -f "$file.tmp"
}

# cfg_get FILE SECTION KEY  ->  prints the value (empty if unset)
cfg_get() {
    local file="$1" section="$2" key="$3"
    awk -v s="[$section]" -v k="$key" '
        $0 == s { inside = 1; next }
        /^\[/   { inside = 0 }
        inside && index($0, k " =") == 1 {
            sub(/^[^=]*= ?/, ""); print; exit
        }' "$file"
}
