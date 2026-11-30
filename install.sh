#!/usr/bin/env bash
set -euo pipefail

# --- Configuration ---
# Set to "pcm5122" (standard InnoMaker HiFi DAC HAT) or "es9038q2m" (HiFi DAC PRO)
DAC_MODEL="pcm5122"
PLAYER_NAME="HiFi Pi"
# Use "0dB" (or "100%") for external amp, "-20dB" (or "60%") for powered speakers
ALSA_VOLUME="100%"

if [[ "$DAC_MODEL" == "pcm5122" ]]; then
  OVERLAY="dtoverlay=allo-boss-dac-pcm512x-audio"
elif [[ "$DAC_MODEL" == "es9038q2m" ]]; then
  OVERLAY="dtoverlay=allo-katana-dac-audio"
else
  echo "Invalid DAC_MODEL. Use 'pcm5122' or 'es9038q2m'."
  exit 1
fi

echo "=== Stage 1: System, DAC Overlay, Wi-Fi & SD Wear Reduction ==="

# 1. Configure /boot/firmware/config.txt
CONFIG_FILE="/boot/firmware/config.txt"

sudo sed -i 's/^dtparam=audio=on/#dtparam=audio=on/' "$CONFIG_FILE"
sudo sed -i 's/^dtoverlay=vc4-kms-v3d$/dtoverlay=vc4-kms-v3d,noaudio/' "$CONFIG_FILE"
if ! grep -q "^${OVERLAY}$" "$CONFIG_FILE"; then
  echo "$OVERLAY" | sudo tee -a "$CONFIG_FILE" > /dev/null
fi

# 2. Move systemd-journald logs to RAM
sudo sed -i 's/^#\?Storage=.*/Storage=volatile/' /etc/systemd/journald.conf
sudo sed -i 's/^#\?RuntimeMaxUse=.*/RuntimeMaxUse=32M/' /etc/systemd/journald.conf
sudo rm -rf /var/log/journal/*
sudo systemctl restart systemd-journald

# 3. Mount /tmp and /var/tmp as tmpfs & add noatime to /
if ! grep -q "tmpfs /tmp" /etc/fstab; then
  echo "tmpfs /tmp tmpfs defaults,noatime,nosuid,nodev,size=64M 0 0" | sudo tee -a /etc/fstab > /dev/null
fi
if ! grep -q "tmpfs /var/tmp" /etc/fstab; then
  echo "tmpfs /var/tmp tmpfs defaults,noatime,nosuid,nodev,size=32M 0 0" | sudo tee -a /etc/fstab > /dev/null
fi
sudo sed -i '/[[:space:]]\/[[:space:]]/ s/defaults/defaults,noatime/' /etc/fstab

# 4. Disable Wi-Fi power saving
WIFI_CON=$(nmcli -t -f NAME,TYPE connection show | grep ':802-11-wireless' | cut -d: -f1 | head -n1)
if [[ -n "$WIFI_CON" ]]; then
  sudo nmcli connection modify "$WIFI_CON" 802-11-wireless.powersave 2
fi

# 5. Install dependencies & configure unattended security upgrades
sudo apt update && sudo apt upgrade -y
sudo apt install -y curl libasound2-dev unattended-upgrades

echo 'Unattended-Upgrade::Automatic-Reboot "true";' | sudo tee /etc/apt/apt.conf.d/51unattended-upgrades-local > /dev/null
echo 'Unattended-Upgrade::Automatic-Reboot-Time "04:30";' | sudo tee -a /etc/apt/apt.conf.d/51unattended-upgrades-local > /dev/null
sudo dpkg-reconfigure -f noninteractive unattended-upgrades
sudo apt clean

# Check if DAC overlay is active yet; if not, prompt for reboot before Stage 2
if ! grep -qE "BossDAC|AlloKatana" /proc/asound/cards 2>/dev/null; then
  echo ""
  echo "Stage 1 complete. Rebooting is required to load the InnoMaker DAC overlay."
  echo "After rebooting, run ./install.sh again to install Caldera Music."
  read -rp "Reboot now? [Y/n]: " REBOOT_ANS
  if [[ "${REBOOT_ANS:-Y}" =~ ^[Yy]$ ]]; then
    sudo reboot
  fi
  exit 0
fi

echo "=== Stage 2: ALSA Mixer & Caldera Music Headless ==="

# 6. Set ALSA mixer volume and store state
amixer -c 0 sset 'Digital' "$ALSA_VOLUME" unmute || true
sudo alsactl store

# 7. Install Caldera Music Headless
if [[ ! -d "$HOME/caldera-music" ]]; then
  curl -sSL https://releases.caldera.homes/music/headless/install.sh | bash
fi

"$HOME/caldera-music/caldera-music" --set audio.sampleRate=0

# 8. Enable linger & start Caldera service
sudo loginctl enable-linger "$USER"
systemctl --user enable --now caldera-music

# 9. Configure nightly Caldera auto-update timer
mkdir -p "$HOME/.config/systemd/user"

cat << 'EOF' > "$HOME/.config/systemd/user/caldera-update.service"
[Unit]
Description=Update Caldera Music Headless
After=caldera-music.service

[Service]
Type=oneshot
ExecStart=/usr/bin/curl -fsS -X POST http://127.0.0.1:32500/api/update/start
EOF

cat << 'EOF' > "$HOME/.config/systemd/user/caldera-update.timer"
[Unit]
Description=Nightly Caldera Music Headless Update Check

[Timer]
OnCalendar=*-*-* 04:00:00
RandomizedDelaySec=15m
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl --user daemon-reload
systemctl --user enable --now caldera-update.timer

echo ""
echo "=== Setup Complete! ==="
echo "Run the command below to link your Plex account and name your player:"
echo "  ~/caldera-music/caldera-music --login --player-name \"$PLAYER_NAME\""