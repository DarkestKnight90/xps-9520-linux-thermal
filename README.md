# Dell XPS 15 9520 (i9-12900HK) Linux Thermal & Fan Fix

Portable, distro-agnostic package that eliminates CPU thermal throttling on the Dell XPS 15 9520 (`i9-12900HK` + `RTX 3050 Ti`) on Linux.

## What It Fixes
1. **Unlocks full fan speed (~5,900 / 5,600 RPM):** Dell's EC caps stock fans around ~3,600 RPM even at 100°C and disables legacy port `0xb2` SMM on BIOS `1.45.0`. The DKMS module adds `"XPS 15 9520"` (`0x34a3` / `0x35a3` over WMI `F1DDEE52-063C-4784-A11E-8A06684B9B01`) to `dell-smm-hwmon`.
2. **Eliminates PROCHOT throttling (`0 ms` across sustained 20-thread load):** Enforces **42 W PL1 / 50 W PL2 / 2 s Tau** on both MSR (`intel-rapl:0`) and MMIO (`intel-rapl-mmio:0`) RAPL while on AC/USB-C PD power, plus `powersave` + `balance_performance` HWP EPP and `platform_profile=performance`.
3. **Shared-heatsink Thermal Guard:** If simultaneous CPU + RTX 3050 Ti load (or high ambient temp) pushes CPU ≥ **95°C** for 3 s, smoothly steps PL1/PL2 down to **35 W / 40 W** (preventing harsh 100°C PROCHOT drops to 2.1 GHz) and restores **42 W / 50 W** once cooled ≤ **87°C**.
4. **Battery & `s2idle` Suspend Aware:** Automatically switches to **25 W / 35 W / `balance_power`** when unplugged (`BAT_MANAGE=1`, disableable if using TLP), restores BIOS auto fan control *before* entering `s2idle` sleep via `/usr/lib/systemd/system-sleep/xps-fan-sleep`, and re-syncs RAPL/EPP immediately on wake.
5. **Zero SMM Polling Stalls:** Caches `hwmon` paths and avoids redundant WMI SMM writes (~3.3 ms each) while fans are already running at max speed.

## Tuned Values (`/etc/xps-thermal.conf`)

| Setting | Default | Purpose |
| :--- | :---: | :--- |
| `AC_PL1_W` / `AC_PL2_W` / `AC_TAU_S` | `42` / `50` / `2` | Sustained & burst wattage + 2 s Tau on AC |
| `AC_GOVERNOR` / `AC_EPP` | `powersave` / `balance_performance` | Cool/quiet idle (~48–50°C), full boost under load |
| `HIGH_TEMP_C` / `LOW_TEMP_C` | `78` / `66` | Max-fan trigger (2 s) & BIOS-auto release (5 s) |
| `THERMAL_GUARD_HIGH_C` / `LOW_C` | `95` / `87` | Steps to `35 W / 40 W` under heavy CPU+dGPU heat |
| `BAT_MANAGE` (`BAT_PL1_W` / `PL2_W`) | `1` (`25` / `35`) | Quiet, efficient battery profile when unplugged |

*(Tip: Monitoring tools that poll NVML continuously—such as `btop` with GPU monitoring enabled—keep the RTX 3050 Ti awake at ~3.6 W in `D0/P8` instead of `0 W` `D3cold`. Hide the GPU box in `btop` when idle or on battery to let the dGPU power down completely.)*

## Prerequisites (Fresh Distro)

- **Pop!_OS / Ubuntu / Debian:**
  ```bash
  sudo apt install dkms build-essential linux-headers-$(uname -r) python3 curl
  ```
- **Fedora / Nobara:**
  ```bash
  sudo dnf install dkms kernel-devel kernel-headers gcc make python3 curl
  ```
- **Arch / CachyOS / EndeavourOS:**
  ```bash
  sudo pacman -S dkms linux-headers base-devel python curl
  ```

## Install / Reload / Uninstall

```bash
# Install or upgrade live system
sudo ./install.sh

# Edit config and reload live without restarting
sudo nano /etc/xps-thermal.conf
sudo systemctl reload xps-fan-daemon

# Check status & logs
systemctl status xps-fan-daemon
journalctl -u xps-fan-daemon -n 30

# Uninstall cleanly
sudo ./uninstall.sh
```
