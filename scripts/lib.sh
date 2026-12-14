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

# --- Map login (Caddy) -------------------------------------------------------
CADDYFILE="${CADDYFILE:-/etc/caddy/Caddyfile}"
# Who may log in to the map. One "ROLE EMAIL BCRYPT_HASH" line per person,
# ROLE is admin or friend. Managed by scripts/map-login.sh.
MAP_LOGINS="${MAP_LOGINS:-/etc/caddy/map-logins}"
# MAP_HOST and REDIRECT_FROM, saved by install-map-proxy.sh so map-login.sh
# can render the Caddyfile again without asking.
MAP_PROXY_CONF="${MAP_PROXY_CONF:-/etc/caddy/map-proxy.conf}"

# render_caddyfile
# Writes $CADDYFILE from files/Caddyfile.template, the map tokens and
# $MAP_LOGINS, checks it with caddy, and keeps the previous file as
# $CADDYFILE.bak. It does not reload Caddy.
render_caddyfile() {
    local MAP_HOST="" REDIRECT_FROM="" relay access share tmp
    # shellcheck disable=SC1090
    source "$MAP_PROXY_CONF"
    relay="$(cfg_get "$VALHEIMONE_CFG" LiveMap RelayKey)"
    access="$(cfg_get "$VALHEIMONE_CFG" LiveMap AccessToken)"
    share="$(cfg_get "$VALHEIMONE_CFG" LiveMap ShareToken)"
    if [ -z "$relay" ] || [ -z "$access" ] || [ -z "$share" ]; then
        echo "A map token is empty in $VALHEIMONE_CFG. Run scripts/install-valheimone.sh first." >&2
        return 1
    fi
    if ! grep -q . "$MAP_LOGINS" 2>/dev/null; then
        echo "No map logins yet. Add one with: bash scripts/map-login.sh add-admin EMAIL" >&2
        return 1
    fi

    # The file holds the tokens and password hashes: root and caddy only.
    tmp="$(umask 027; mktemp "$CADDYFILE.new.XXXXXX")"
    # Values go through the environment, not the command line, so they never
    # show in the process list.
    MAP_HOST="$MAP_HOST" RELAY_KEY="$relay" ACCESS_TOKEN="$access" SHARE_TOKEN="$share" \
    awk -v logins="$MAP_LOGINS" '
        function fill(line) {
            gsub(/\{\{MAP_HOST\}\}/, ENVIRON["MAP_HOST"], line)
            # Tokens are hex, so they are safe as gsub replacements.
            gsub(/\{\{RELAY_KEY\}\}/, ENVIRON["RELAY_KEY"], line)
            gsub(/\{\{SHARE_TOKEN\}\}/, ENVIRON["SHARE_TOKEN"], line)
            return line
        }
        BEGIN {
            while ((getline l < logins) > 0) {
                split(l, f, " ")
                if (f[2] == "") continue
                users = users "\t\t\t" f[2] " " f[3] "\n"
                if (f[1] == "admin") admins = admins "\t\t\t" f[2] " " ENVIRON["ACCESS_TOKEN"] "\n"
            }
        }
        $0 ~ /^[ \t]*\{\{LOGINS\}\}[ \t]*$/       { printf "%s", users; next }
        $0 ~ /^[ \t]*\{\{ADMIN_TOKENS\}\}[ \t]*$/ { printf "%s", admins; next }
        { print fill($0) }
    ' "$REPO_DIR/files/Caddyfile.template" > "$tmp"
    if [ -n "$REDIRECT_FROM" ]; then
        # A temporary redirect that keeps the path and the ?token= part of the address.
        printf '\n%s {\n\tredir https://%s{uri}\n}\n' "$REDIRECT_FROM" "$MAP_HOST" >> "$tmp"
    fi
    chown root:caddy "$tmp"
    chmod 640 "$tmp"
    if ! caddy validate --adapter caddyfile --config "$tmp" >/dev/null 2>"$tmp.err"; then
        echo "The new Caddyfile did not pass caddy validate; $CADDYFILE is unchanged:" >&2
        tail -n 5 "$tmp.err" >&2
        rm -f "$tmp" "$tmp.err"
        return 1
    fi
    rm -f "$tmp.err"
    [ -f "$CADDYFILE" ] && cp -p "$CADDYFILE" "$CADDYFILE.bak"
    mv "$tmp" "$CADDYFILE"
}
