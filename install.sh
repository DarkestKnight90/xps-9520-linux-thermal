#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Please run as root: sudo ./install.sh"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="dell-smm-hwmon-xps9520"
VER="1.0"
DKMS_DIR="/usr/src/${PKG}-${VER}"
KVER="$(uname -r)"
KMAJMIN="$(echo "$KVER" | grep -oE '^[0-9]+\.[0-9]+')"

echo "=== 1. Checking prerequisites ==="
for tool in dkms make gcc python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Missing required tool: $tool (see README.md for distro install commands)"
    exit 1
  fi
done
if [ ! -d "/lib/modules/${KVER}/build" ]; then
  echo "Missing kernel headers at /lib/modules/${KVER}/build (see README.md)"
  exit 1
fi

patch_whitelist() {
  local target="$1"
  if grep -q '"XPS 15 9520"' "$target"; then
    echo "  XPS 15 9520 whitelist entry already present."
    return 0
  fi
  python3 - "$target" <<'PY'
import sys
path = sys.argv[1]
src = open(path).read()
needle = "static const struct dmi_system_id i8k_whitelist_fan_control[]"
idx = src.find(needle)
if idx == -1:
    sys.exit("Could not find i8k_whitelist_fan_control in dell-smm-hwmon.c")
brace = src.find("{", idx)
entry = """
\t{
\t\t.ident = "Dell XPS 15 9520",
\t\t.matches = {
\t\t\tDMI_MATCH(DMI_SYS_VENDOR, "Dell Inc."),
\t\t\tDMI_EXACT_MATCH(DMI_PRODUCT_NAME, "XPS 15 9520"),
\t\t},
\t\t.driver_data = (void *)&i8k_fan_control_data[I8K_FAN_34A3_35A3],
\t},"""
open(path, "w").write(src[:brace+1] + entry + src[brace+1:])
print("  Patched XPS 15 9520 (0x34a3/0x35a3) into i8k_whitelist_fan_control.")
PY
}

echo "=== 2. Preparing dell-smm-hwmon DKMS source for kernel ${KVER} ==="
systemctl stop xps-fan-daemon.service 2>/dev/null || true
if dkms status "${PKG}/${VER}" 2>/dev/null | grep -q "${PKG}"; then
  dkms remove "${PKG}/${VER}" --all || true
fi
rm -rf "${DKMS_DIR}"
mkdir -p "${DKMS_DIR}"
cp "${SCRIPT_DIR}/dkms/Makefile" "${SCRIPT_DIR}/dkms/dkms.conf" "${DKMS_DIR}/"

FETCHED=0
if command -v curl >/dev/null 2>&1; then
  URLS=(
    "https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain/drivers/hwmon/dell-smm-hwmon.c?h=linux-${KMAJMIN}.y"
    "https://raw.githubusercontent.com/torvalds/linux/v${KMAJMIN}/drivers/hwmon/dell-smm-hwmon.c"
    "https://raw.githubusercontent.com/pop-os/linux/master/drivers/hwmon/dell-smm-hwmon.c"
  )
  for url in "${URLS[@]}"; do
    if curl -fsSL --max-time 10 "$url" -o "${DKMS_DIR}/dell-smm-hwmon.c.tmp" 2>/dev/null \
       && grep -q "i8k_whitelist_fan_control" "${DKMS_DIR}/dell-smm-hwmon.c.tmp"; then
      mv "${DKMS_DIR}/dell-smm-hwmon.c.tmp" "${DKMS_DIR}/dell-smm-hwmon.c"
      echo "  Fetched valid dell-smm-hwmon.c from: $url"
      FETCHED=1
      break
    fi
    rm -f "${DKMS_DIR}/dell-smm-hwmon.c.tmp"
  done
fi

if [ "$FETCHED" -eq 0 ]; then
  echo "  Using bundled dell-smm-hwmon.c."
  cp "${SCRIPT_DIR}/dkms/dell-smm-hwmon.c" "${DKMS_DIR}/dell-smm-hwmon.c"
fi
patch_whitelist "${DKMS_DIR}/dell-smm-hwmon.c"

echo "=== 3. Building & installing DKMS module ==="
dkms add -m "${PKG}" -v "${VER}"
if ! dkms build -m "${PKG}" -v "${VER}"; then
  if [ "$FETCHED" -eq 1 ]; then
    echo "  Upstream source failed to build against ${KVER}; retrying with bundled source..."
    dkms remove "${PKG}/${VER}" --all || true
    cp "${SCRIPT_DIR}/dkms/dell-smm-hwmon.c" "${DKMS_DIR}/dell-smm-hwmon.c"
    patch_whitelist "${DKMS_DIR}/dell-smm-hwmon.c"
    dkms add -m "${PKG}" -v "${VER}"
    dkms build -m "${PKG}" -v "${VER}"
  else
    exit 1
  fi
fi
dkms install -m "${PKG}" -v "${VER}" --force
depmod -a

echo "=== 4. Reloading dell_smm_hwmon ==="
modprobe -r dell_smm_hwmon 2>/dev/null || true
modprobe dell_smm_hwmon
echo "  Loaded: $(modinfo -n dell_smm_hwmon)"

echo "=== 5. Installing config, sleep hook & systemd daemon ==="
if [ ! -f /etc/xps-thermal.conf ]; then
  install -m 0644 "${SCRIPT_DIR}/xps-thermal.conf" /etc/xps-thermal.conf
else
  echo "  Keeping existing /etc/xps-thermal.conf (updated defaults written to /etc/xps-thermal.conf.new)"
  install -m 0644 "${SCRIPT_DIR}/xps-thermal.conf" /etc/xps-thermal.conf.new
fi

SLEEP_DIR="/usr/lib/systemd/system-sleep"
[ ! -d "$SLEEP_DIR" ] && [ -d "/lib/systemd/system-sleep" ] && SLEEP_DIR="/lib/systemd/system-sleep"
if [ -d "$SLEEP_DIR" ]; then
  install -m 0755 "${SCRIPT_DIR}/xps-fan-sleep" "${SLEEP_DIR}/xps-fan-sleep"
  echo "  Installed suspend/resume hook: ${SLEEP_DIR}/xps-fan-sleep"
fi

install -m 0755 "${SCRIPT_DIR}/xps-fan-daemon" /usr/local/sbin/xps-fan-daemon
install -m 0644 "${SCRIPT_DIR}/xps-fan-daemon.service" /etc/systemd/system/xps-fan-daemon.service
systemctl daemon-reload
systemctl enable --now xps-fan-daemon.service
sleep 1
systemctl status xps-fan-daemon.service --no-pager | head -n 15
echo "=== DONE ==="
