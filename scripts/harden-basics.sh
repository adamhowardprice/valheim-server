#!/usr/bin/env bash
# Basic hardening for the VPS: fail2ban, a default-deny firewall, and automatic
# security updates.
# Run as root on the VPS, after harden-ssh.sh:  bash scripts/harden-basics.sh
#
# Safe to run again. Keep your current SSH session open until you have tested
# a new login from another terminal.
#
# Undo:  ufw disable        (firewall)
#        systemctl disable --now fail2ban
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y fail2ban python3-systemd ufw unattended-upgrades

# --- fail2ban --------------------------------------------------------------
# Bans an address for an hour after 5 failed SSH logins within 10 minutes.
install -m 644 "$REPO_DIR/files/fail2ban-jail.local" /etc/fail2ban/jail.local
fail2ban-client -t
systemctl enable fail2ban
systemctl restart fail2ban

# --- Firewall --------------------------------------------------------------
# Default deny for incoming traffic. SSH is allowed BEFORE the firewall is
# switched on, so this cannot cut off the session it runs in.
ssh_port="$(sshd -T 2>/dev/null | awk '$1 == "port" { print $2; exit }')"
ssh_port="${ssh_port:-22}"

ufw default deny incoming
ufw default allow outgoing
ufw allow "${ssh_port}/tcp" comment "SSH"
ufw allow 2456:2458/udp comment "Valheim"
ufw allow 80,443/tcp comment "Map (Caddy)"
ufw --force enable

# --- Automatic security updates -------------------------------------------
# Installs Ubuntu security patches daily. It does not reboot the server and
# does not update Valheim.
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
systemctl enable --now unattended-upgrades

# --- Summary ---------------------------------------------------------------
echo
echo "fail2ban:"
sleep 2
fail2ban-client status sshd || echo "  The sshd jail is not running. Check: journalctl -u fail2ban --no-pager | tail -n 20"
echo
ufw status verbose

cat <<EOF

From a NEW terminal on your Mac, check that SSH still works before closing this session.
Then join the game from the Xbox and open the map, to confirm the firewall lets both through.

  Banned addresses:   fail2ban-client status sshd
  Unban an address:   fail2ban-client set sshd unbanip ADDRESS
  Firewall rules:     ufw status numbered

A second Valheim server on this VPS needs its own ports opened, for example:
  ufw allow 2459:2461/udp comment "Holmgard"
EOF
