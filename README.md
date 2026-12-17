# Nura for OnePlus 7 Pro (`guacamole`)

[![SoC: Snapdragon 855](https://img.shields.io/badge/SoC-Qualcomm%20SM8150-blue.svg)](https://wiki.nura.eco/wiki/Qualcomm_Snapdragon_855_(SM8150))
[![Platform: Nura / postmarketOS](https://img.shields.io/badge/Platform-Nura%20(postmarketOS)-brightgreen.svg)](https://wiki.nura.eco)
[![Kernel: mainline 7.3](https://img.shields.io/badge/Kernel-mainline%207.3-informational.svg)](flows/k73/README.md)
[![Arch: aarch64](https://img.shields.io/badge/Arch-aarch64-orange.svg)](https://wiki.nura.eco/wiki/Category:Aarch64)

**Mainline Linux on the OnePlus 7 Pro, as a daily-usable phone.** This
repository has everything needed to run **postmarketOS / Nura** with Plasma
Mobile or Phosh: kernel patches, device packages, firmware packaging, a
one-command build and install flow (`./nura`), and the notes from getting
there.

> [!WARNING]
> **Experimental. Use at your own risk.** Installing needs an unlocked
> bootloader and writes to partitions; it can erase your data or leave the
> phone unbootable, so back up first. It was tested on specific units, so check
> charging and temperatures on your own. No support or warranty
> ([GPLv3](LICENSE), sections 15–16).

## What works

| | |
| :--- | :--- |
| **Display** | Native 3120×1440 at 90 Hz (Samsung DSC command-mode panel) |
| **Touch, buttons, rotation** | Multi-touch, volume keys, auto-rotate and automatic brightness |
| **GPU** | Adreno 640: OpenGL ES 3.2 and Vulkan 1.3 (Freedreno, Turnip) |
| **Wi-Fi and Bluetooth** | 2.4 and 5 GHz, Wi-Fi wake-up from sleep, Bluetooth input devices |
| **Sound** | Stereo speakers and the main microphone |
| **Rear cameras** | Main, telephoto and ultra-wide: photos, video and autofocus |
| **Charging** | Battery level, USB-PD charging up to 15 W, charge limits |
| **USB** | SSH over USB, USB drives and other devices (OTG) |

## In testing

| | |
| :--- | :--- |
| **Kernel 7.3** | Mainline 7.3 runs on the test phone with deep sleep; the install still uses 7.0 |
| **Cameras** | libcamera 0.8, smoother video recording |
| **External display** | Up to 3440×1440 through USB-C docks and HDMI adapters; some powered docks fail |
| **NFC** | Reads tags; off by default |
| **Sensors** | Gyroscope and compass stream data; not yet calibrated |
| **Modem** | Detected; SIM, SMS and mobile data untested |
| **Video decoding** | Hardware H.264 and HEVC at 1080p (opt-in kernel set) |

## Not working yet

- **Phone calls:** call audio and the earpiece
- **Pop-up selfie camera**
- **Fingerprint reader**
- **Warp Charge** (charging stops at 15 W)

Details for every part, with drivers and patches: [hardware notes](docs/HARDWARE_NOTES.md).

## Get started

Follow [INSTALL.md](INSTALL.md). In short:

```sh
./nura prereqs                        # what to install on the host
./nura fetch --lineage-ota OTA_ZIP    # tools, and the stock dtbo from the OTA
./nura firmware OTA_ZIP               # firmware bundles (INSTALL.md names the OTAs)
./nura baseline                       # pinned pmaports and pmbootstrap
./nura kernel && ./nura build         # kernel, then rootfs and boot image
./nura debug-image                    # rescue image the installer needs
./nura install                        # writes userdata, after a typed confirmation
```

Boot images are always tried from RAM (`fastboot boot`) before they are
flashed to `boot_b`. More: [build environment](docs/BUILD_ENVIRONMENT.md),
[documentation index](docs/README.md).

## Thanks

Built on [postmarketOS](https://postmarketos.org) and its
[SM8150 kernel](https://gitlab.postmarketos.org/soc/qualcomm-sm8150/linux),
on [libcamera](https://libcamera.org), and on the OnePlus 7T Pro
[hotdog bring-up](https://github.com/Sr-0w/hotdog-linux-bringup), a sibling
SM8150 phone: our display, speaker, charger, DisplayPort and reboot patches
started from its work (each patch names its origin).
