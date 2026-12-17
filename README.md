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
| :white_check_mark: **Display** | Native 3120×1440 at 90 Hz (Samsung DSC command-mode panel) |
| :white_check_mark: **Touch, buttons, rotation** | Multi-touch, volume keys, auto-rotate and automatic brightness |
| :white_check_mark: **GPU** | Adreno 640: OpenGL ES 3.2 and Vulkan 1.3 (Freedreno, Turnip) |
| :white_check_mark: **Wi-Fi and Bluetooth** | 2.4 and 5 GHz, Wi-Fi wake-up from sleep, Bluetooth input devices |
| :white_check_mark: **Sound** | Stereo speakers and the main microphone |
| :white_check_mark: **Sleep** | Deep sleep on the 7.3 kernel, waking on the power button or alarms |
| :white_check_mark: **USB** | SSH over USB, USB drives and other devices (OTG) |
| :construction: **Cameras** | All three rear cameras (main, telephoto, ultra-wide): photos, video, autofocus. Not yet: the pop-up selfie camera |
| :construction: **Charging** | Battery level, USB-PD charging up to 15 W, charge limits. Not yet: Warp Charge |
| :construction: **External display** | Up to 3440×1440 through USB-C docks and HDMI adapters |
| :construction: **NFC** | Reads tags; off by default |
| :construction: **Sensors** | Gyroscope and compass stream data; not yet calibrated |
| :construction: **Modem** | Detected; calls, SMS and mobile data still untested. Call audio is in progress |
| :test_tube: **Video decoding** | Hardware H.264 and HEVC decoding at 1080p (opt-in kernel set) |
| :x: **Fingerprint** | Not working |

Patch-level details for every part: [hardware notes](docs/HARDWARE_NOTES.md).
What runs on the test phone today: [workspace status](docs/WORKSPACE_STATUS.md).

## The journey so far

| When | Milestone |
| :--- | :--- |
| **Oct 2026** | First boot on a mainline kernel. Within a week: display at 90 Hz, touch, GPU, speakers, Wi-Fi, Bluetooth, charging and auto-rotate |
| **Nov 2026** | The rc4 releases: Plasma Mobile and Phosh images; USB-C docks and external displays; NFC; all three rear cameras with autofocus; first suspend; hardware video decoding; a fresh clone builds and installs with `./nura` |
| **Dec 2026** | Mainline **7.3** kernel on the phone: deep sleep with the audio DSP running, the cameras stable with the screen off, and libcamera 0.8 in testing |

About 200 commits so far, and close to 100 kernel patches on top of mainline 7.3
([7.3 set](flows/k73/README.md); the installed [7.0 set](flows/rc4/README.md)).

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

This installs the 7.0 kernel; the 7.3 kernel is still a test image that boots
from RAM first and leaves the installed system alone. Boot images are always
tried from RAM (`fastboot boot`) before they are flashed to `boot_b`. The variables, pins and recovery paths are in
[BUILD_ENVIRONMENT.md](docs/BUILD_ENVIRONMENT.md).

## Where to read more

- [docs/README.md](docs/README.md): which document answers which question
- [docs/HARDWARE_NOTES.md](docs/HARDWARE_NOTES.md): specifications, the full support table, board quirks and firmware sources
- [flows/rc4/topics/](flows/rc4/topics/): per-subsystem write-ups (suspend, sensors, video, Wi-Fi wake-up and more)
- [docs/PORTING.md](docs/PORTING.md): what another distribution needs
- [docs/PLAN.md](docs/PLAN.md): the roadmap and history by phase

## Next up

- **Calls:** call audio, the earpiece, and SIM, SMS and data tests
- **Cameras:** libcamera 0.8, smoother video, the pop-up selfie camera
- **Battery:** charge measurements and the Warp Charge protocol
- **Sensors:** calibrate the gyroscope and compass; proximity during calls
- **Upstream:** send the generic kernel and libcamera fixes to their projects

## Thanks

Built on [postmarketOS](https://postmarketos.org), the
[sm8150-mainline](https://gitlab.com/sm8150-mainline) work,
[libcamera](https://libcamera.org), and the OnePlus 7T Pro (`hotdog`)
bring-up.
