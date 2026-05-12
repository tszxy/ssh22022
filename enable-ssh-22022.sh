#!/usr/bin/env bash
set -euo pipefail

PORT="${1:-22022}"
SSHD_CONFIG="/etc/ssh/sshd_config"
DROPIN_DIR="/etc/ssh/sshd_config.d"
DROPIN_FILE="${DROPIN_DIR}/99-port-${PORT}.conf"

need_root() {
  if [ "$(id -u)" -ne 0 ]; then
    echo "Please run as root: sudo bash $0 ${PORT}"
    exit 1
  fi
}

valid_port() {
  case "$PORT" in
    ''|*[!0-9]*)
      echo "Invalid port: ${PORT}"
      exit 1
      ;;
  esac

  if [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
    echo "Port must be between 1 and 65535."
    exit 1
  fi
}

backup_sshd_config() {
  local backup="${SSHD_CONFIG}.bak.$(date +%Y%m%d%H%M%S)"
  cp -a "$SSHD_CONFIG" "$backup"
  echo "Backup created: ${backup}"
}

configure_sshd_port() {
  if sshd -T >/dev/null 2>&1 && [ -d "$DROPIN_DIR" ]; then
    printf 'Port %s\n' "$PORT" > "$DROPIN_FILE"
    echo "SSH drop-in written: ${DROPIN_FILE}"
  else
    if grep -Eq '^[#[:space:]]*Port[[:space:]]+' "$SSHD_CONFIG"; then
      sed -i.tmp -E "s/^[#[:space:]]*Port[[:space:]]+.*/Port ${PORT}/" "$SSHD_CONFIG"
      rm -f "${SSHD_CONFIG}.tmp"
    else
      printf '\nPort %s\n' "$PORT" >> "$SSHD_CONFIG"
    fi
    echo "SSH config updated: ${SSHD_CONFIG}"
  fi
}

open_firewall_port() {
  if command -v ufw >/dev/null 2>&1; then
    ufw allow "${PORT}/tcp" || true
    echo "ufw rule added for ${PORT}/tcp"
  fi

  if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
    firewall-cmd --permanent --add-port="${PORT}/tcp"
    firewall-cmd --reload
    echo "firewalld rule added for ${PORT}/tcp"
  fi

  if command -v iptables >/dev/null 2>&1; then
    if ! iptables -C INPUT -p tcp --dport "$PORT" -j ACCEPT >/dev/null 2>&1; then
      iptables -I INPUT -p tcp --dport "$PORT" -j ACCEPT
      echo "iptables rule added for ${PORT}/tcp"
    else
      echo "iptables already allows ${PORT}/tcp"
    fi

    if command -v netfilter-persistent >/dev/null 2>&1; then
      netfilter-persistent save || true
    elif command -v service >/dev/null 2>&1 && service iptables status >/dev/null 2>&1; then
      service iptables save || true
    fi
  fi
}

test_sshd_config() {
  if sshd -t; then
    echo "SSH config test passed."
  else
    echo "SSH config test failed. Restore the backup shown above before restarting SSH."
    exit 1
  fi
}

reload_sshd() {
  if systemctl list-unit-files | grep -q '^sshd\.service'; then
    systemctl reload sshd || systemctl restart sshd
  elif systemctl list-unit-files | grep -q '^ssh\.service'; then
    systemctl reload ssh || systemctl restart ssh
  elif command -v service >/dev/null 2>&1; then
    service sshd reload || service ssh reload || service sshd restart || service ssh restart
  else
    echo "Could not reload SSH automatically. Please reload or restart sshd manually."
    exit 1
  fi
  echo "SSH service reloaded."
}

show_result() {
  echo
  echo "Done. Test from your local machine with:"
  echo "  ssh -p ${PORT} user@your_vps_ip"
  echo
  echo "Keep your current SSH session open until the new port works."
  echo "After confirming ${PORT} works, you may close port 22 if you want."
}

need_root
valid_port
backup_sshd_config
open_firewall_port
configure_sshd_port
test_sshd_config
reload_sshd
show_result
