#!/usr/bin/env bash
set -euo pipefail

# Homelab QDevice & Gatus Deployment / Update Script
# Must be run directly on the target Linux device as root. Idempotent.
# Usage:
#   ./deploy.sh           Deploy configs/services (downloads Gatus only if missing)
#   ./deploy.sh --update  Download Gatus binary for GATUS_VERSION and restart

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "Run deploy.sh directly on the target Linux device." >&2
  exit 1
fi

if [[ $EUID -ne 0 ]]; then
  echo "This script must be run as root." >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

UPDATE_BINARY=false
for arg in "$@"; do
  case "${arg}" in
    --update|--upgrade) UPDATE_BINARY=true ;;
    *) echo "Unknown option: ${arg}" >&2; exit 1 ;;
  esac
done

if [[ ! -f .env ]]; then
  echo "[ERROR] .env not found. Copy .env.example to .env and fill in your secrets:" >&2
  echo "        cp .env.example .env && chmod 600 .env" >&2
  exit 1
fi

if [[ ! -f configs/gatus.yaml ]]; then
  echo "[ERROR] configs/gatus.yaml not found. Copy configs/gatus.yaml.example to configs/gatus.yaml and add your endpoints:" >&2
  echo "        cp configs/gatus.yaml.example configs/gatus.yaml" >&2
  exit 1
fi

chmod 600 "${SCRIPT_DIR}/.env"
set -a
# shellcheck disable=SC1091
. ./.env
set +a

for var in MQTT_HOST MQTT_USER MQTT_PASS TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID GATUS_VERSION GITHUB_REPO; do
  val="${!var:-}"
  if [[ -z "${val}" || "${val}" == "change_me" ]]; then
    echo "[ERROR] ${var} must be set to a real value in .env" >&2
    exit 1
  fi
done

case "$(uname -m)" in
  x86_64|amd64)  GO_ARCH="amd64" ;;
  aarch64|arm64) GO_ARCH="arm64" ;;
  armv7l|armhf)  GO_ARCH="armv7" ;;
  *) echo "[ERROR] Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

install_if_changed() {
  local src="$1" dst="$2" mode="$3"
  if [[ ! -f "${dst}" ]] || ! cmp -s "${src}" "${dst}"; then
    if [[ -f "${dst}" ]]; then
      cp -a "${dst}" "${dst}.bak-$(date +%Y%m%d%H%M%S)"
    fi
    install -m "${mode}" "${src}" "${dst}"
    return 0
  fi
  return 1
}

echo "==> [1/3] Linking .env directly (chmod 600)..."
mkdir -p /etc/gatus /opt/gatus
ln -sfn "${SCRIPT_DIR}/.env" /etc/default/qdevice-mqtt
ln -sfn "${SCRIPT_DIR}/.env" /etc/gatus/gatus.env

ENV_CHANGED=false
ENV_HASH="$(sha256sum "${SCRIPT_DIR}/.env" | awk '{print $1}')"
if [[ ! -f /etc/gatus/.env.sha256 ]] || [[ "$(cat /etc/gatus/.env.sha256)" != "${ENV_HASH}" ]]; then
  echo "${ENV_HASH}" > /etc/gatus/.env.sha256
  chmod 600 /etc/gatus/.env.sha256
  ENV_CHANGED=true
fi

echo "==> [2/3] Deploying QDevice MQTT telemetry..."
MQTT_CHANGED="${ENV_CHANGED}"
if install_if_changed configs/qdevice-mqtt-push.sh /usr/local/bin/qdevice-mqtt-push.sh 755; then
  MQTT_CHANGED=true
fi
SYSTEMD_CHANGED=false
for unit in qdevice-mqtt.service qdevice-mqtt.timer gatus.service; do
  if install_if_changed "systemd/${unit}" "/etc/systemd/system/${unit}" 644; then
    SYSTEMD_CHANGED=true
  fi
done
if [[ "${SYSTEMD_CHANGED}" == "true" ]]; then
  systemctl daemon-reload
fi
systemctl enable --now qdevice-mqtt.timer
if [[ "${MQTT_CHANGED}" == "true" ]]; then
  rm -f /run/qdevice_mqtt_discovered
  systemctl restart qdevice-mqtt.timer
fi

echo "==> [3/3] Deploying Gatus (${GO_ARCH})..."
GATUS_CHANGED="${ENV_CHANGED}"
if [[ ! -x /opt/gatus/gatus || "${UPDATE_BINARY}" == "true" ]]; then
  DL_URL="https://github.com/${GITHUB_REPO}/releases/download/gatus-${GATUS_VERSION}/gatus-linux-${GO_ARCH}"
  echo "    Downloading ${DL_URL}..."
  curl -fsSL "${DL_URL}" -o /opt/gatus/gatus.tmp
  chmod +x /opt/gatus/gatus.tmp
  mv /opt/gatus/gatus.tmp /opt/gatus/gatus
  GATUS_CHANGED=true
fi

if install_if_changed configs/gatus.yaml /etc/gatus/config.yaml 644; then
  GATUS_CHANGED=true
fi

systemctl enable gatus.service
if [[ "${GATUS_CHANGED}" == "true" || "${SYSTEMD_CHANGED}" == "true" ]] || ! systemctl is-active --quiet gatus.service; then
  systemctl restart gatus.service
  sleep 2
  if ! systemctl is-active --quiet gatus.service; then
    echo "[ERROR] gatus.service failed to start! Check configs/gatus.yaml and journalctl -u gatus -n 20" >&2
    journalctl -u gatus -n 20 --no-pager >&2 || true
    exit 1
  fi
fi

echo "==> Deployment complete."
systemctl is-active corosync-qnetd gatus qdevice-mqtt.timer
