#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Please run as root: sudo ./uninstall.sh"
  exit 1
fi

PKG="dell-smm-hwmon-xps9520"
VER="1.0"

echo "Stopping and disabling xps-fan-daemon..."
systemctl disable --now xps-fan-daemon.service 2>/dev/null || true
rm -f /etc/systemd/system/xps-fan-daemon.service
rm -f /usr/local/sbin/xps-fan-daemon
rm -f /usr/lib/systemd/system-sleep/xps-fan-sleep /lib/systemd/system-sleep/xps-fan-sleep
rm -f /etc/xps-thermal.conf /etc/xps-thermal.conf.new
systemctl daemon-reload

echo "Restoring BIOS automatic fan control..."
H=$(grep -l "^dell_smm$" /sys/class/hwmon/hwmon*/name 2>/dev/null | xargs -r dirname || true)
[ -n "$H" ] && echo 2 > "$H/pwm1_enable" 2>/dev/null || true

echo "Removing DKMS module..."
if dkms status "${PKG}/${VER}" 2>/dev/null | grep -q "${PKG}"; then
  dkms remove "${PKG}/${VER}" --all || true
fi
rm -rf "/usr/src/${PKG}-${VER}"
depmod -a
modprobe -r dell_smm_hwmon 2>/dev/null || true
modprobe dell_smm_hwmon 2>/dev/null || true

echo "Uninstalled cleanly. Reboot or switch power profile to reset RAPL power limits."
