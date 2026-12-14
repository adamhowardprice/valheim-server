#!/usr/bin/env bash
# Manages who can log in to the live map at https://<map host>.
# Run as root on the VPS:
#
#   bash scripts/map-login.sh add-admin you@example.com    # asks for your password; full admin view
#   bash scripts/map-login.sh add a@example.com b@example.com
#                                  # friends; their password starts as the game server password
#   bash scripts/map-login.sh password a@example.com       # asks for a new password for that login
#   bash scripts/map-login.sh remove a@example.com
#   bash scripts/map-login.sh list
#
# The username is the email address, stored in lowercase, so tell people to type it
# in lowercase. Friends see the map as on the
# share link; admins see the admin view. Only bcrypt hashes are stored, in
# /etc/caddy/map-logins (root and caddy only). After a change the Caddyfile is
# rendered again and Caddy reloads; the game server is not touched.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1; }

valid_email() {
    [[ "$1" =~ ^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]+$ ]]
}

# hash_password: reads the password on stdin, prints a bcrypt hash.
# caddy reads stdin when it is not a terminal, so the password is never an argument.
hash_password() { caddy hash-password; }

ask_password() {
    local pw pw2
    while true; do
        read -r -s -p "Password for $1 (12+ characters): " pw; echo >&2
        read -r -s -p "Same password again: " pw2; echo >&2
        if [ "$pw" != "$pw2" ]; then echo "They did not match." >&2
        elif [ "${#pw}" -lt 12 ]; then echo "Use at least 12 characters." >&2
        else printf '%s\n' "$pw"; return; fi
    done
}

server_password() {
    local line
    line="$(grep -m1 '^VH_PASSWORD=' /etc/valheim.env 2>/dev/null || true)"
    if [ -z "$line" ]; then
        echo "No VH_PASSWORD in /etc/valheim.env." >&2
        exit 1
    fi
    printf '%s\n' "${line#VH_PASSWORD=}"
}

has_login() { awk -v e="$1" '$2 == e { f = 1 } END { exit !f }' "$MAP_LOGINS"; }

# set_login ROLE EMAIL HASH: adds the login, or replaces it if the email is there.
set_login() {
    local tmp
    tmp="$(umask 077; mktemp "$MAP_LOGINS.XXXXXX")"
    awk -v e="$2" '$2 != e' "$MAP_LOGINS" > "$tmp"
    printf '%s %s %s\n' "$1" "$2" "$3" >> "$tmp"
    install_logins "$tmp"
}

install_logins() {
    chown root:caddy "$1"
    chmod 640 "$1"
    mv "$1" "$MAP_LOGINS"
}

role_of() { awk -v e="$1" '$2 == e { print $1 }' "$MAP_LOGINS"; }

apply() {
    # install-map-proxy.sh renders the Caddyfile itself after adding the first login.
    [ "${MAP_LOGIN_NO_APPLY:-}" = 1 ] && return
    if [ ! -f "$MAP_PROXY_CONF" ]; then
        echo "Saved. The map proxy is not set up yet; scripts/install-map-proxy.sh will use these logins."
        return
    fi
    render_caddyfile
    systemctl reload caddy
    echo "Caddy reloaded."
}

[ $# -ge 1 ] || usage
cmd="$1"; shift
# Caddy compares usernames exactly, so emails are kept in lowercase.
set -- "${@,,}"
if [ ! -f "$MAP_LOGINS" ]; then
    install -m 640 -o root -g caddy /dev/null "$MAP_LOGINS"
fi

case "$cmd" in
    add-admin|add|password|remove)
        [ $# -ge 1 ] || usage
        for email in "$@"; do
            if ! valid_email "$email"; then
                echo "'$email' does not look like an email address." >&2
                exit 1
            fi
        done
        ;;
esac

case "$cmd" in
    add-admin)
        [ $# -eq 1 ] || usage
        set_login admin "$1" "$(ask_password "$1" | hash_password)"
        echo "$1 can log in with the admin view."
        apply
        ;;
    add)
        pw_hash="$(server_password | hash_password)"
        for email in "$@"; do
            if has_login "$email"; then
                echo "$email already has a login; left as it is."
                continue
            fi
            set_login friend "$email" "$pw_hash"
            echo "$email can log in with the game server password."
        done
        apply
        ;;
    password)
        [ $# -eq 1 ] || usage
        if ! has_login "$1"; then echo "$1 has no login." >&2; exit 1; fi
        set_login "$(role_of "$1")" "$1" "$(ask_password "$1" | hash_password)"
        echo "Changed the password for $1."
        apply
        ;;
    remove)
        for email in "$@"; do
            if ! has_login "$email"; then echo "$email has no login." >&2; continue; fi
            if [ "$(role_of "$email")" = admin ] \
                    && [ "$(awk '$1 == "admin"' "$MAP_LOGINS" | wc -l)" -le 1 ]; then
                echo "$email is the last admin; add another admin first." >&2
                exit 1
            fi
            tmp="$(umask 077; mktemp "$MAP_LOGINS.XXXXXX")"
            awk -v e="$email" '$2 != e' "$MAP_LOGINS" > "$tmp"
            install_logins "$tmp"
            echo "Removed $email."
        done
        apply
        ;;
    list)
        awk '{ print $1 "\t" $2 }' "$MAP_LOGINS" | sort
        ;;
    *)
        usage
        ;;
esac
