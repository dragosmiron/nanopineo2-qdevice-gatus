#!/bin/sh
set -eu

ENV_FILE="/etc/default/qdevice-mqtt"
if [ ! -f "$ENV_FILE" ]; then
  echo "Missing $ENV_FILE" >&2
  exit 1
fi
# shellcheck disable=SC1090
. "$ENV_FILE"

DEVICE_ID="${DEVICE_ID:-nanopineo2_qdevice}"
DEVICE_NAME="${DEVICE_NAME:-NanoPi NEO2 QDevice}"
STATE_TOPIC="${DEVICE_ID}/state"
DISCOVERY_FLAG="/run/qdevice_mqtt_discovered"

pub() {
  mosquitto_pub -h "$MQTT_HOST" -u "$MQTT_USER" -P "$MQTT_PASS" "$@"
}

# Publish Home Assistant MQTT Discovery configs once per boot (retained)
if [ ! -f "$DISCOVERY_FLAG" ]; then
  DEV="\"device\":{\"identifiers\":[\"${DEVICE_ID}\"],\"name\":\"${DEVICE_NAME}\",\"manufacturer\":\"FriendlyElec\",\"model\":\"$(uname -m)\"}"

  pub -r -t "homeassistant/sensor/nanopineo2_qdevice_cpu/config" -m "{\"name\":\"CPU Used\",\"unique_id\":\"nanopineo2_qdevice_cpu\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.cpu_pct }}\",\"unit_of_measurement\":\"%\",\"state_class\":\"measurement\",\"icon\":\"mdi:cpu-64-bit\",\"expire_after\":120,$DEV}"

  pub -r -t "homeassistant/sensor/nanopineo2_qdevice_mem/config" -m "{\"name\":\"Memory Used\",\"unique_id\":\"nanopineo2_qdevice_mem\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.mem_pct }}\",\"unit_of_measurement\":\"%\",\"state_class\":\"measurement\",\"icon\":\"mdi:memory\",\"expire_after\":120,$DEV}"

  pub -r -t "homeassistant/sensor/nanopineo2_qdevice_temp/config" -m "{\"name\":\"SoC Temperature\",\"unique_id\":\"nanopineo2_qdevice_temp\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.temp_c }}\",\"device_class\":\"temperature\",\"unit_of_measurement\":\"°C\",\"state_class\":\"measurement\",\"expire_after\":120,$DEV}"

  pub -r -t "homeassistant/sensor/nanopineo2_qdevice_clients/config" -m "{\"name\":\"Connected Clients\",\"unique_id\":\"nanopineo2_qdevice_clients\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.clients }}\",\"state_class\":\"measurement\",\"icon\":\"mdi:server-network\",\"expire_after\":120,$DEV}"

  pub -r -t "homeassistant/binary_sensor/nanopineo2_qdevice_service/config" -m "{\"name\":\"QNetd Service\",\"unique_id\":\"nanopineo2_qdevice_service\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.service }}\",\"device_class\":\"running\",\"payload_on\":\"ON\",\"payload_off\":\"OFF\",\"expire_after\":120,$DEV}"

  pub -r -t "homeassistant/sensor/nanopineo2_qdevice_uptime/config" -m "{\"name\":\"Uptime\",\"unique_id\":\"nanopineo2_qdevice_uptime\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.uptime_s }}\",\"device_class\":\"duration\",\"unit_of_measurement\":\"s\",\"state_class\":\"measurement\",\"icon\":\"mdi:timer-outline\",\"expire_after\":120,$DEV}"

  pub -r -t "homeassistant/sensor/nanopineo2_qdevice_disk/config" -m "{\"name\":\"Disk Used\",\"unique_id\":\"nanopineo2_qdevice_disk\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.disk_pct }}\",\"unit_of_measurement\":\"%\",\"state_class\":\"measurement\",\"icon\":\"mdi:micro-sd\",\"expire_after\":120,$DEV}"

  pub -r -t "homeassistant/sensor/nanopineo2_qdevice_load/config" -m "{\"name\":\"Load 1m\",\"unique_id\":\"nanopineo2_qdevice_load\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.load_1m }}\",\"state_class\":\"measurement\",\"icon\":\"mdi:gauge\",\"expire_after\":120,$DEV}"

  pub -r -t "homeassistant/sensor/nanopineo2_qdevice_freq/config" -m "{\"name\":\"CPU Frequency\",\"unique_id\":\"nanopineo2_qdevice_freq\",\"state_topic\":\"$STATE_TOPIC\",\"value_template\":\"{{ value_json.cpu_mhz }}\",\"device_class\":\"frequency\",\"unit_of_measurement\":\"MHz\",\"state_class\":\"measurement\",\"icon\":\"mdi:sine-wave\",\"expire_after\":120,$DEV}"

  touch "$DISCOVERY_FLAG"
fi

# CPU usage % over a 1-second sample
read -r _ u1 n1 s1 i1 w1 q1 sq1 st1 _ < /proc/stat
sleep 1
read -r _ u2 n2 s2 i2 w2 q2 sq2 st2 _ < /proc/stat
tot1=$((u1 + n1 + s1 + i1 + w1 + q1 + sq1 + st1))
tot2=$((u2 + n2 + s2 + i2 + w2 + q2 + sq2 + st2))
idle1=$((i1 + w1))
idle2=$((i2 + w2))
dt=$((tot2 - tot1))
di=$((idle2 - idle1))
if [ "$dt" -gt 0 ]; then
  cpu_pct=$(awk -v dt="$dt" -v di="$di" "BEGIN { printf \"%.2f\", ((dt - di) * 100.0) / dt }")
else
  cpu_pct="0.00"
fi

# RAM usage %
mem_pct=$(awk "/MemTotal:/ {t=\$2} /MemAvailable:/ {a=\$2} END { printf \"%.2f\", ((t - a) * 100.0) / t }" /proc/meminfo)

# SoC temperature C (falls back to 0 if thermal_zone0 is absent)
temp_raw=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo 0)
temp_c=$(awk -v t="$temp_raw" "BEGIN { printf \"%.2f\", t / 1000.0 }")

# Uptime (seconds), Root disk %, 1m load, CPU frequency (MHz)
uptime_s=$(awk "{ printf \"%d\", \$1 }" /proc/uptime)
disk_pct=$(df -P / | awk "NR==2 { gsub(/%/,\"\",\$5); print \$5 }")
load_1m=$(awk "{ print \$1 }" /proc/loadavg)
freq_khz=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null || echo 0)
cpu_mhz=$(awk -v f="$freq_khz" "BEGIN { printf \"%d\", f / 1000 }")

# QNetd status & connected clients
if systemctl is-active --quiet corosync-qnetd; then
  svc="ON"
  q_out=$(corosync-qnetd-tool -s 2>/dev/null || true)
  clients=$(printf "%s\n" "$q_out" | awk -F: "/Connected clients:/ {gsub(/[^0-9]/,\"\",\$2); print \$2}")
  clients=${clients:-0}
else
  svc="OFF"
  clients=0
fi

pub -t "$STATE_TOPIC" -m "{\"cpu_pct\":${cpu_pct},\"mem_pct\":${mem_pct},\"temp_c\":${temp_c},\"clients\":${clients},\"service\":\"${svc}\",\"uptime_s\":${uptime_s},\"disk_pct\":${disk_pct},\"load_1m\":${load_1m},\"cpu_mhz\":${cpu_mhz}}"
