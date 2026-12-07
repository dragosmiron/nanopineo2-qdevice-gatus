# NanoPi NEO2 QDevice & Out-of-Band Monitor

Reproducible, idempotent setup for a **FriendlyElec NanoPi NEO2** (`aarch64`, Armbian Debian/Ubuntu) acting as:
- **Proxmox Corosync QDevice** (`corosync-qnetd` tie-breaker vote)
- **Home Assistant MQTT Telemetry** (`qdevice-mqtt.timer` every 30s)
- **Out-of-Band Homelab Monitor** (**Gatus** on `:8080` with Telegram alerting)

## Quickstart (Fresh Armbian SD Card)

1. Boot Armbian, ensure `/root/.ssh/authorized_keys` has your SSH key, and clone this repo on the device:
   ```bash
   git clone https://github.com/dragosmiron/nanopineo2-qdevice-gatus.git /root/nanopineo2-qdevice-gatus
   cd /root/nanopineo2-qdevice-gatus
   ```

2. Bootstrap OS, microSD wear optimizations (`Storage=volatile`, `noatime,commit=120`, `tmpfs /tmp`), and `corosync-qnetd`:
   ```bash
   chmod +x bootstrap-os.sh deploy.sh
   ./bootstrap-os.sh
   ```

3. Configure secrets and endpoints (both `.env` and `configs/gatus.yaml` are gitignored):
   ```bash
   cp .env.example .env
   chmod 600 .env
   nano .env

   cp configs/gatus.yaml.example configs/gatus.yaml
   nano configs/gatus.yaml
   ```

4. Deploy services (downloads `gatus-linux-arm64` from this repo's GitHub Release if not already installed):
   ```bash
   ./deploy.sh
   ```

## Updating Configs or Gatus

Re-run `./deploy.sh` after editing `configs/gatus.yaml` or `.env`. Only changed files are backed up and only affected services restart.

To upgrade Gatus:
1. Trigger the **Build Gatus (linux/arm64)** GitHub Action with the target `gatus_version`.
2. Update `GATUS_VERSION` in `.env` and run `./deploy.sh --update`.

## Proxmox QDevice Pairing (New / Re-flashed SD Card)

If `bootstrap-os.sh` reports that `/etc/corosync/qnetd/nssdb/cert9.db` is missing, run on a Proxmox node (`pve1` or `pve3`):
```bash
pvecm qdevice remove   # only if replacing a previous SD card
pvecm qdevice setup <NANOPI_IP>
```
