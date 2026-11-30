# Raspberry Pi 4 InnoMaker DAC & Caldera Music Streamer

A complete, end-to-end guide and automated setup script for building a headless, bit-perfect Plex music streamer using a **Raspberry Pi 4**, an **InnoMaker ("Innoberry") HiFi DAC HAT**, and **Caldera Music Headless** over Wi-Fi.

---

## Features & Architecture

- **Headless OS:** Built on **Raspberry Pi OS Lite (64-bit)** to eliminate desktop GUI overhead and avoid PipeWire/PulseAudio interference, giving Caldera direct access to ALSA.
- **Bit-Perfect Audio:** Disables onboard headphone and HDMI audio so your InnoMaker DAC locks cleanly onto ALSA `card 0` with native sample rate switching (`audio.sampleRate=0`).
- **Wi-Fi Stability:** Disables wireless power-saving sleep so the streamer never drops off Plexamp's cast list.
- **Hands-Free Maintenance:** Automates nightly Caldera Music updates via a `systemd` timer and unattended OS security patches.
- **SD Card Longevity:** Moves `systemd-journald` logs, `/tmp`, and `/var/tmp` into RAM (`tmpfs`) and enables `noatime` to minimize flash wear.

---

## Supported InnoMaker DAC HATs

Identify your specific HAT board before running the installer:

| Model | DAC Chipset | Device Tree Overlay |
| :--- | :--- | :--- |
| **InnoMaker HiFi DAC HAT** | Burr-Brown PCM5122 | `dtoverlay=allo-boss-dac-pcm512x-audio` |
| **InnoMaker HiFi DAC PRO** | ESS Sabre ES9038Q2M | `dtoverlay=allo-katana-dac-audio` |

---

## Quick Start (Automated Install)

### 1. Flash Raspberry Pi OS Lite (64-bit)
1. Open **Raspberry Pi Imager** on your computer.
2. Choose **Raspberry Pi 4** as the device and **Raspberry Pi OS (Other) → Raspberry Pi OS Lite (64-bit)** as the OS.
3. Click **Next → Edit Settings** (OS Customisation):
   - Set a **hostname** (e.g., `caldera-pi`), **username**, and **password**.
   - Configure your **Wi-Fi SSID, password, and country** (prefer a **5 GHz** network).
   - Under **Services**, enable **SSH** with password authentication.
4. Write the image to your microSD card.
5. With the Pi powered off, seat the InnoMaker DAC HAT firmly onto all 40 GPIO pins, insert the SD card, and power it on.

### 2. Run `install.sh`
Connect via SSH (`ssh <username>@caldera-pi.local`), download `install.sh` (or copy it onto the Pi), and run it:

```bash
chmod +x install.sh
./install.sh
```

> **Note:** If you copied `install.sh` from a Windows machine, strip any CRLF (`\r`) line endings first:
> ```bash
> sed -i 's/\r$//' install.sh
> ```

1. **Stage 1** disables onboard/HDMI audio, configures the InnoMaker overlay, moves logs/temp folders to RAM, disables Wi-Fi power saving, and sets up unattended security updates. Accept the reboot prompt when finished.
2. After the Pi reboots (~30 seconds), SSH back in and run `./install.sh` a **second time** to complete **Stage 2** (ALSA mixer configuration, Caldera Music Headless installation, `systemd` service setup, and the nightly update timer).
3. Link your Plex account and name your player using the command printed at the end of the script:
   ```bash
   ~/caldera-music/caldera-music --login --player-name "HiFi Pi"
   ```

---

## Manual Step-by-Step Setup

If you prefer to configure everything manually without running `install.sh`, follow the steps below.

### 1. Enable the InnoMaker DAC & Disable HDMI/Onboard Audio
1. Edit `/boot/firmware/config.txt`:
   ```bash
   sudo nano /boot/firmware/config.txt
   ```
2. Comment out onboard audio:
   ```ini
   #dtparam=audio=on
   ```
3. Append `,noaudio` to the VC4 KMS overlay so HDMI audio does not claim ALSA cards `0` and `1`:
   ```ini
   dtoverlay=vc4-kms-v3d,noaudio
   ```
4. At the bottom under `[all]`, add the overlay matching your DAC HAT:
   ```ini
   # InnoMaker HiFi DAC HAT (PCM5122)
   dtoverlay=allo-boss-dac-pcm512x-audio

   # InnoMaker HiFi DAC PRO (ES9038Q2M)
   # dtoverlay=allo-katana-dac-audio
   ```
5. Save, exit, and reboot (`sudo reboot`).
6. Confirm your DAC is now `card 0`:
   ```bash
   cat /proc/asound/cards
   ```
7. Open `alsamixer`, set **Digital** volume to `0dB` (89–100% for an external amplifier, or `-20dB` if connected directly to active speakers), press `Esc`, and persist the state:
   ```bash
   sudo alsactl store
   ```

### 2. Install & Configure Caldera Music Headless
```bash
sudo apt update && sudo apt upgrade -y
sudo apt install -y curl libasound2-dev

curl -sSL https://releases.caldera.homes/music/headless/install.sh | bash

~/caldera-music/caldera-music --login --player-name "HiFi Pi"
~/caldera-music/caldera-music --set audio.sampleRate=0

sudo loginctl enable-linger $USER
systemctl --user enable --now caldera-music
```

### 3. Disable Wi-Fi Power Saving
Prevent the wireless adapter from sleeping during idle periods:
```bash
sudo nmcli connection modify preconfigured 802-11-wireless.powersave 2
sudo systemctl restart NetworkManager
```
*(Run `nmcli connection show` if your Wi-Fi profile name is different from `preconfigured`.)*

### 4. Configure Nightly Auto-Updates

#### Caldera Music Headless (`systemd` Timer)
Create `~/.config/systemd/user/caldera-update.service`:
```ini
[Unit]
Description=Update Caldera Music Headless
After=caldera-music.service

[Service]
Type=oneshot
ExecStart=/usr/bin/curl -fsS -X POST http://127.0.0.1:32500/api/update/start
```

Create `~/.config/systemd/user/caldera-update.timer`:
```ini
[Unit]
Description=Nightly Caldera Music Headless Update Check

[Timer]
OnCalendar=*-*-* 04:00:00
RandomizedDelaySec=15m
Persistent=true

[Install]
WantedBy=timers.target
```

Enable the timer:
```bash
systemctl --user daemon-reload
systemctl --user enable --now caldera-update.timer
```

#### Raspberry Pi OS Security Patches
```bash
sudo apt install -y unattended-upgrades
sudo dpkg-reconfigure --priority=low unattended-upgrades
```
In `/etc/apt/apt.conf.d/50unattended-upgrades`, uncomment and set:
```text
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:30";
```

### 5. Reduce SD Card Wear
1. **Store `journald` logs in RAM** (`/etc/systemd/journald.conf`):
   ```ini
   [Journal]
   Storage=volatile
   RuntimeMaxUse=32M
   ```
   Remove old disk journals and restart:
   ```bash
   sudo rm -rf /var/log/journal/*
   sudo systemctl restart systemd-journald
   ```
2. **Mount `/tmp` and `/var/tmp` in RAM and enable `noatime`** (`/etc/fstab`):
   - Add `,noatime` to the root (`/`) mount options (e.g., `defaults,noatime`).
   - Append:
     ```text
     tmpfs   /tmp      tmpfs   defaults,noatime,nosuid,nodev,size=64M   0  0
     tmpfs   /var/tmp  tmpfs   defaults,noatime,nosuid,nodev,size=32M   0  0
     ```
   - Reboot (`sudo reboot`) to apply.

---

## Useful Verification Commands

```bash
# Confirm DAC is card 0
cat /proc/asound/cards

# Check Caldera playback daemon status
systemctl --user status caldera-music

# Check nightly auto-update timer
systemctl --user list-timers

# Confirm logs and temp directories are in RAM
journalctl --disk-usage
df -h /tmp /var/tmp
findmnt -n -o OPTIONS /
```