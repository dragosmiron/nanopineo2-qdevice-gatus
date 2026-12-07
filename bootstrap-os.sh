#!/usr/bin/env bash
set -euo pipefail

# NanoPi NEO2 Bootstrap & microSD Wear Optimization Script
# Prepares a fresh Armbian Debian/Ubuntu host for Corosync QDevice + Gatus.
# Safe to re-run (idempotent). Run as root.

if [[ $EUID -ne 0 ]]; then
  echo "This script must be run as root." >&2
  exit 1
fi

echo "==> [1/5] Checking SSH authorized_keys & hardening..."
if [[ ! -s /root/.ssh/authorized_keys ]]; then
  echo "[ERROR] /root/.ssh/authorized_keys is missing or empty. Add your SSH key first!" >&2
  exit 1
fi

mkdir -p /etc/ssh/sshd_config.d
SSHD_TMP="$(mktemp)"
cat << 'EOF' > "${SSHD_TMP}"
PermitRootLogin prohibit-password
PasswordAuthentication no
EOF
if ! cmp -s "${SSHD_TMP}" /etc/ssh/sshd_config.d/00-hardening.conf; then
  install -m 644 "${SSHD_TMP}" /etc/ssh/sshd_config.d/00-hardening.conf
  sshd -t && systemctl reload ssh
fi
rm -f "${SSHD_TMP}"

echo "==> [2/5] Configuring volatile journald (microSD wear protection)..."
mkdir -p /etc/systemd/journald.conf.d
JOURNALD_TMP="$(mktemp)"
cat << 'EOF' > "${JOURNALD_TMP}"
[Journal]
Storage=volatile
RuntimeMaxUse=32M
EOF
if ! cmp -s "${JOURNALD_TMP}" /etc/systemd/journald.conf.d/00-volatile.conf; then
  install -m 644 "${JOURNALD_TMP}" /etc/systemd/journald.conf.d/00-volatile.conf
  systemctl restart systemd-journald
fi
rm -f "${JOURNALD_TMP}"

echo "==> [3/5] Checking /etc/fstab microSD mount options & disabling Wi-Fi..."
if awk '$2 == "/" && $3 == "ext4" {print $4}' /etc/fstab | grep -vq "commit=120"; then
  cp /etc/fstab "/etc/fstab.bak-$(date +%Y%m%d%H%M%S)"
  awk '$2 == "/" && $3 == "ext4" && $4 !~ /commit=120/ { $4 = $4 ",noatime,commit=120" } { print }' /etc/fstab > /etc/fstab.new
  mv /etc/fstab.new /etc/fstab
fi
if ! awk '$2 == "/tmp"' /etc/fstab | grep -q "tmpfs"; then
  echo "tmpfs /tmp tmpfs defaults,nosuid,nodev 0 0" >> /etc/fstab
fi
systemctl disable --now wpa_supplicant.service 2>/dev/null || true

echo "==> [4/5] Installing packages (corosync-qnetd, mosquitto-clients, curl, git)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq corosync-qnetd mosquitto-clients curl git ca-certificates
systemctl enable --now corosync-qnetd.service

echo "==> [5/5] Checking Proxmox QDevice pairing..."
if [[ ! -f /etc/corosync/qnetd/nssdb/cert9.db ]]; then
  echo ""
  echo "[ACTION REQUIRED] QDevice is not paired with Proxmox yet."
  echo "Run on a Proxmox node (e.g. pve1 or pve3):"
  echo "  pvecm qdevice remove   # only if replacing a previous SD card"
  echo "  pvecm qdevice setup $(hostname -I | awk '{print $1}')"
  echo ""
else
  echo "    QDevice NSS database already present."
fi

echo "==> Bootstrap complete."
