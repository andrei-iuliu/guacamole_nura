# Nura for OnePlus 7 Pro (`oneplus-guacamole`)

[![Target SoC: Snapdragon 855](https://img.shields.io/badge/SoC-Qualcomm%20SM8150-blue.svg)](https://wiki.nura.eco/wiki/Qualcomm_Snapdragon_855_(SM8150))
[![Platform: Nura / postmarketOS](https://img.shields.io/badge/Platform-Nura%20(postmarketOS)-brightgreen.svg)](https://wiki.nura.eco)
[![Architecture: aarch64](https://img.shields.io/badge/Arch-aarch64-orange.svg)](https://wiki.nura.eco/wiki/Category:Aarch64)

This repository contains the bringup workspace, kernel patches, device tree sources, firmware packages, helper utilities, and documentation for running **postmarketOS / Nura** on the **OnePlus 7 Pro** (codename `guacamole`).

> [!WARNING]
> **Experimental. Use at your own risk.** This was developed and tested on
> specific OnePlus 7 Pro units with the software of the time; other units,
> variants or updates may behave differently. The procedures need an unlocked
> bootloader and write to partitions, so they can erase your data or leave the
> phone unbootable: back up first. Verify charging and thermal behaviour on
> your own unit. Documents describe the state when they were written. No
> support or warranty is provided ([GPLv3](LICENSE), sections 15–16).

The current working checkpoint is **rc4t with Plasma**: the rootfs lives on
`userdata`, and its boot image was on `boot_b` until 9 Dec 2026. Since then the
test phone runs the 7.3 test image of [flows/k73](flows/k73/README.md), which
since 15 Dec 2026 reaches deep sleep; the rc4t image is the way back. Speakers, Bluetooth
and Wi-Fi work; see
[workspace status](docs/WORKSPACE_STATUS.md), the authoritative record of what
is installed, for verification results and known issues. Local tools, chroots,
firmware bundles and images are not stored in Git; a fresh clone recreates its
baseline with `./nura baseline`.

**To build and install from a fresh clone, follow [INSTALL.md](INSTALL.md)** (`./nura`).
The [build environment and local-input checklist](docs/BUILD_ENVIRONMENT.md)
has the details behind each step.
For the original prepared 7.0 netboot setup, see [archive/README.md](archive/README.md):
`archive/scripts/serve_7_0.sh` (USB networking, NBD server on port 10000) and
`archive/scripts/boot_7_0.sh` (temporary boot of `build/7.0/boot.img`) are
superseded and do not run from `archive/` as-is. `scripts/ssh_phone.sh` still
connects over USB once the phone is up.

The speaker fix is included in the default image. See
[the 7.0 bring-up report](docs/SM8150_7_0_BRINGUP.md) for build and hardware status.

The separate [three-rear-camera candidate](docs/REAR_CAMERA_7_0_BRINGUP.md)
uses `7.0.0-sm8150-rear1` and an isolated musl libcamera stack alongside the
system libraries. The user confirmed all three rear cameras work in the camera
app and video records, with choppy recording still under investigation.
Its historical netboot rootfs uses port 10001. The current rc4j image instead
uses local userdata; the older camera results do not establish rc4j camera health.

---

## Device Specifications

| Attribute | Value |
| :--- | :--- |
| **Model** | OnePlus 7 Pro (`GM1910`, `GM1911`, `GM1913`, `GM1917`, etc.) |
| **Codename** | `guacamole` (`oneplus-guacamole`) |
| **Chipset** | Qualcomm Snapdragon 855 (`SM8150`) |
| **CPU** | 8-core Kryo 485 (1x 2.84 GHz Prime + 3x 2.42 GHz Gold + 4x 1.78 GHz Silver) |
| **GPU** | Qualcomm Adreno 640 (`qcom,adreno-640.1`) |
| **Display** | 6.67" Curved Fluid AMOLED, 3120x1440 (19.5:9), 90Hz Command-Mode DSC |
| **Touchscreen** | Samsung `s6sy761` I2C Touchscreen (`&i2c17` @ `0x48`) |
| **Storage** | 128 GB / 256 GB UFS 3.0 (`/dev/sda` through `/dev/sdf`) |
| **RAM** | 6 GB / 8 GB / 12 GB LPDDR4X |
| **Partition Scheme** | Standard Android A/B slot system (non-super) |
| **Access Method** | USB Ethernet Gadget (`172.16.42.1`) + Wayland GUI (Phosh or Plasma) |

---

## Hardware Support Status

| Subsystem | Status | Driver / Implementation | Notes |
| :--- | :---: | :--- | :--- |
| **Bootloader (ABL)** | :white_check_mark: Working | Qualcomm ABL | The rc4t image (on `boot_b` until 9 Dec 2026; now the 7.3 test image is) uses the ABL-quarantine DTB wrapper and preserves stock DTBO; test images are RAM-booted first with `fastboot boot`; historical setups zeroed DTBO |
| **Display (DRM/KMS)** | :white_check_mark: Working | `panel-samsung-oneplus-dsc` + MSM DPU/DSI | Native 3120x1440 @ 90Hz Command-Mode DSC with 2 slices/packet |
| **Touchscreen** | :white_check_mark: Working | `samsung,s6sy761` on `&i2c17` (`0x48`) | Powered via PM8150 `ldo17` (3.0V) + GPIO 119 1.8V rail pull-up |
| **Storage (UFS)** | :white_check_mark: Working | `ufshcd-qcom` | Capped at HS-G3 (kernel patch `0010`): HS-G4 link errors silently dropped writes; rootfs is a pmOS image on `userdata` |
| **USB Peripheral** | :white_check_mark: Working | `dwc3-qcom` / USB gadget | CDC NCM / RNDIS gadget for SSH (`user@172.16.42.1`) |
| **USB Host (OTG)** | :white_check_mark: Working | `dwc3-qcom` role switch + PM8150B Type-C / VBUS | Dual-role port managed by `qcom,pmic-typec`; a USB thumb drive enumerates at SuperSpeed and mounts in Files. USB gadget/SSH still works when attached to a PC |
| **Battery & Charging** | :construction: WIP | `bq27411` gauge + PM8150B SMB5 charger + `guacamole-chgctrl` | Percentage, charging and plugged-in state work (4.35 V / 3 A, kernel patches `0011`, `0012`, `0018`, `0019`); charge policy daemon sets the input limit from the USB-PD contract, DCP 1.8 A, thermal throttling and an optional charge window, and reports the source type; DCP (5 V/1.8 A) and USB-PD 5 V/3 A (15 W) verified; 9 V PD negotiates (kernel patches `0020`–`0022` and `0024`) but the board never passes 9 V to the PMIC, so 15 W is the ceiling; Warp Charge unsupported |
| **Auto-rotate** | :white_check_mark: Working | SLPI sensor DSP (SSC) + `hexagonrpcd` + `iio-sensor-proxy` | LSM6DSM accelerometer through the sensor DSP (kernel patch `0017`, SLPI firmware, patched `hexagonrpcd`/`iio-sensor-proxy`, udev mount matrix); Phosh rotates, verified across reboots; Plasma rotates with iio-sensor-proxy 3.9-r101 (fixes KWin's startup claim, verified 2026-11-22; see `flows/rc4/topics/sensors/README.md`); see "Sensors" in `docs/PLAN.md` |
| **Brightness Sensor** | :white_check_mark: Working | SLPI sensor DSP (SSC) + `iio-sensor-proxy` | Live SSC identifies STK2232 light/proximity (2026-11-14); Phosh automatic brightness works with `ambient-enabled` set to true (off by default); proximity reports but is untested |
| **Camera** | :construction: Rear working | SM8150 CAMSS / CCI + libcamera | All three rear cameras work in the camera app, including recording (choppy). The main and tele autofocus actuators bind (kernel patch `0075`); focus behaviour is untested. The pop-up front camera is disabled in the device tree; see `docs/FRONT_CAMERA_FEASIBILITY.md` |
| **Gyroscope & Compass** | :construction: Streaming | SLPI sensor DSP (SSC) | LSM6DSM gyro, magnetometer and fused compass heading stream through SSC; axes and heading are not yet validated. See `docs/SENSOR_READINESS_20261114.md` |
| **NFC** | :construction: Reads tags | NXP NQ330 (`nxp-nci_i2c`) on I2C9 | Kernel patch `0074` (IRQ on GPIO47 pulled down so UFS clock scaling stays stable). On the 7.3 kernel (16 Dec 2026) `nfctool` polling found a tag and `neard` read a Type 2 (MIFARE) sticker over D-Bus; no clock or firmware patch was needed. Off by default (rfkill), no desktop UI yet; NDEF records and writing are untested. See `docs/RC4K_NFC_SENSORS.md` |
| **DisplayPort (USB-C)** | :construction: Partial | MSM DP + `qcom,pmic-typec` / TCPM | 3440x1440@60 through a powered USB-C dock and an unpowered USB-C to HDMI adapter, with USB through the dock; a self-powered dock still fails USB-PD as the source. See `docs/NURA_RC4.md` |
| **Fingerprint** | :x: Disabled | `goodix_fp` | Driver built, but the device-tree node is disabled and the sensor cannot authenticate |
| **Suspend** | :construction: Manual | s2idle + PM8150 RTC / power key | Manual suspend works, waking on the RTC or the Power button; the modem-rail vote (kernel patch `0044`) is released at every boot. Automatic suspend is off. See `flows/rc4/topics/suspend-fixes/README.md` |
| **Volume Keys** | :white_check_mark: Working | `gpio-keys` (PM8150 GPIO 6/7) | Volume up/down report `KEY_VOLUMEUP`/`KEY_VOLUMEDOWN` |
| **GPU Acceleration** | :white_check_mark: Working | Adreno 640 / Mesa Freedreno & Turnip | GMU v2.0.261 + ZAP shader loaded; native OpenGL ES 3.2 and Vulkan 1.3 |
| **Video Codec (Venus)** | :test_tube: Experimental | `qcom-venus` (IRIS1, HFI 4.x) | Opt-in kernel set (`./nura kernel --optional venus`, rc4t). Decoder H.264/VP8/VP9/HEVC/MPEG-2, encoder H.264/VP8/HEVC; 1080p H.264/HEVC decode bit-exact through GStreamer `v4l2*dec`, 720p H.264 encode works. Alpine's ffmpeg/mpv lack V4L2 M2M; browsers need a VA-API shim. See `flows/rc4/topics/venus/README.md` |
| **Wi-Fi** | :white_check_mark: Working | `ath10k_snoc` (WCN3990) | 2.4 and 5 GHz, DHCP and internet; OxygenOS 12-era WLAN firmware + kernel patch `0009`. Factory MAC as the interface address; NetworkManager uses a stable per-network MAC when connected. WoWLAN is armed (magic packet + disconnect; the disconnect wake is verified, magic packet untested); the GTK rekey is offloaded to the firmware during suspend (kernel patch `0078`), so the AP's group rekey no longer wakes the phone |
| **Bluetooth** | :white_check_mark: Working | `hci_qca` (WCN3990) on UART13 | Scanning and HID devices; stable address from the factory Wi-Fi MAC; audio profiles untested |
| **Modem / MPSS** | :construction: Detected | Hexagon remoteproc / PAS + IPA v4.1 (`rmnet_ipa0`) | ModemManager detects the modem (QMI over QRTR, IPA data path; see [docs/KERNEL_PATCHES.md](docs/KERNEL_PATCHES.md) for the patch map); SIM, registration, data and calls untested, no SIM fitted yet; see "Wi-Fi, Bluetooth & Modem Bringup" in `docs/PLAN.md` |
| **Audio** | :white_check_mark: Speakers & Mic | QDSP6 ADSP + 2x NXP TFA9874 (QUAT MI2S) + WCD9340 (SLIMbus) | Stereo speakers and internal mic working via UCM2; earpiece/call audio and speaker protection pending |

---

## Hardware Notes

### Bootloader DTBO Overlay
Stock OnePlus ABL automatically reads `/dev/block/by-name/dtbo_[slot]` from internal UFS and dynamically splices vendor Android DTBO fragments into the in-memory device tree passed by fastboot. The mainline DTB layout differs from the downstream Android kernel's, so the overlay corrupts nodes and the boot hangs with no output. Zeroing the active slot's `dtbo` partition stops ABL from applying the overlay.

### Native Samsung Command-Mode DSC Display Driver
The OnePlus 7 Pro uses a high-density 1440x3120 90Hz Samsung AMOLED panel requiring **Command Mode (DCS)** and **Display Stream Compression (DSC v1.1)** with **2 slices per packet** (two 720-pixel slices transmitted together). Because Command Mode panels only update their internal Graphic RAM when the host DPU fires DCS write triggers, SimpleFB remains frozen. The `panel-samsung-oneplus-dsc` driver and a patch to the MSM DSI host timing calculations drive the panel at 90 Hz through the MSM DPU.

### Touchscreen Power Rail Routing
The `s6sy761` digitizer IC on the OnePlus 7 Pro is powered by **PM8150 LDO 17** (`vreg_l17a_3p0`, 3.0V), unlike the OnePlus 7T Pro which uses PM8150L. Additionally, GPIO 119 (`tp-1v8-active`) must be driven HIGH to enable the 1.8V digital rail. With both supplies configured, the controller probes at address `0x48` and reports multi-touch events on `/dev/input/event1`.

### Speaker Amplifiers
The loudspeakers are not driven by the WCD9340 codec. Two NXP TFA9874 amplifiers (I2C `0x34` top/earpiece, `0x35` bottom, on `i2c@890000`) receive audio over `QUATERNARY_MI2S_RX` at S24_LE, 48 kHz. Their register profile matches the stock `/vendor/firmware/tfa98xx.cnt`. The WCD9340 on SLIMbus handles the microphones.

### Download-Mode Cookie and Reboot
Qualcomm boot firmware sets a download-mode cookie in TCSR at boot, so any reset that Linux does not mark as clean ends in Qualcomm crashdump mode (`05c6:900e`) instead of a reboot. The SCM driver clears the cookie at probe and on clean shutdown, but only when the device tree describes the register with `qcom,dload-mode`. Without it the driver falls back to an SCM call that does not clear the cookie on SM8150, and reboots with Wi-Fi on (the modem hosting the active WLAN firmware) dropped into crashdump mode. The device tree now adds the TCSR syscon at `0x1fc0000` and `qcom,dload-mode = <&tcsr 0x13000>` on the `scm` node, following the OnePlus 7T Pro bringup (`hotdog-linux-bringup` patch `0098`). Reboots with Wi-Fi on no longer end in crashdump mode. To reboot into the bootloader, turn Wi-Fi off first and run `sudo systemctl reboot --reboot-argument=bootloader`: systemd 262 ignores the argument of plain `reboot bootloader` (see "Bootloader Mechanics & DTBO Zeroing" in `docs/PLAN.md`), and with the WLAN firmware active the modem stop is a hard reset that loses the reboot reason. The `guacamole-wlan-down.service` unit that used to bring the link down at shutdown (device r12) is not in the rc4 device package.

### Wi-Fi and Bluetooth Firmware Source
> [!NOTE]
> The WCN3990 Wi-Fi firmware (`wlanmdsp.mbn`, `WLAN.HL.3.0.c8`), its board data (`board-2.bin`) and the Bluetooth firmware (`crbtfw21.tlv`, `crnv21.bin`) are currently extracted from a LineageOS 24 OTA with `scripts/extract_lineage_firmware.py`. The extraction step creates a local, gitignored tarball that `firmware-oneplus-guacamole` builds from, so the package cannot yet be built from public URLs alone. The modem itself still uses the OxygenOS 11 build.

The public firmware in [sm8150-mainline/firmware-oneplus-sm8150](https://gitlab.com/sm8150-mainline/firmware-oneplus-sm8150) (`WLAN.HL.3.2.0`) does not work. Re-tested on 2026-10-12 with UFS writes verified, both with only its `wlanmdsp.mbn` and with its full modem, `wlanmdsp.mbn` and `board-2.bin` set: the firmware loads and scans, but every connection attempt fails with `vdev-start-response reports status error: -1` on 2.4 GHz and 5 GHz. The earlier failure was therefore not caused by storage corruption. That repository carries no Bluetooth firmware. The `linux-firmware` Bluetooth files (`qca/crbtfw21.tlv` `BTFM.CHE.2.1.3`, generic Qualcomm `qca/crnv21.bin`) also work (tested 2026-10-12: controller setup, scanning and a paired HID mouse). The package keeps the newer LineageOS files (`BTFM.CHE.2.1.5`, OnePlus NV data) because the Wi-Fi firmware needs the LineageOS extraction step anyway.

### Proprietary Firmware (Decompilation Targets)
All DSP and radio firmware is closed-source Qualcomm code. These blobs are long-term targets for decompilation and reverse engineering, with the aim of documenting their interfaces and eventually producing open-source replacements:

| Blob | Version | Runs on | Source |
| :--- | :--- | :--- | :--- |
| `wlanmdsp.mbn` | `WLAN.HL.3.0.c8` | Modem Hexagon DSP (WLAN process domain) | LineageOS 24 OTA |
| `board-2.bin` (`bdwlan.bin`) | — | WCN3990 calibration/board data | LineageOS 24 OTA |
| `crbtfw21.tlv`, `crnv21.bin` | `BTFM.CHE.2.1.5` | WCN3990 Bluetooth core | LineageOS 24 OTA |
| `modem.mdt` / `modem.bNN` | `MPSS.HE.1.0` (OxygenOS 11) | Modem Hexagon DSP | OxygenOS 11 |
| `ipa_fws.mbn` | — | IPA (modem data path) GSI firmware, loaded via TrustZone PAS | LineageOS 24 OTA (`vendor`) |
| `slpi.mdt` / `slpi.bNN` | `SLPI.HY.2.2-00083` (OxygenOS 11) | Sensor DSP (SSC/SEE, LSM6DSM, TCS3701, magnetometer, SAR drivers) | M1DNYT3 firmware repository |
| `sdsp/*.so`, `fastrpc_shell_2` | OxygenOS 11 | Hexagon libraries loaded into the sensor DSP over FastRPC | stock `dsp_b` partition |
| `adsp.mdt` / `adsp.bNN` | OxygenOS | Audio DSP | OxygenOS |
| `a640_zap.mdt` / `a640_zap.bNN` | OxygenOS | GPU secure-mode shader (TrustZone) | OxygenOS |
| `a640_gmu.bin` | `v2.0.261` | Adreno GPU management unit | `linux-firmware` |
| `venus.mdt` / `venus.bNN` | `VIDEO.IR.1.2-00035` | Video codec (Venus/IRIS1); only with the experimental `venus` kernel set, shipped in the kernel package | phone's NON-HLOS `modem_b` |

The sensor (SLPI) image above ships in the firmware package (the sensor DSP runs on the phone; see the Auto-rotate and brightness rows). The compute (CDSP) DSP firmware is not packaged yet.

The Hexagon DSP images are loaded through the TrustZone peripheral authentication service (PAS), which only accepts images signed by Qualcomm/OnePlus on a production device. An open-source rebuild of those images could not be loaded on retail hardware, so for them the realistic goal is documentation of the firmware interfaces (QMI, WMI, FastRPC) rather than a drop-in replacement.


---

## Repository Structure

```
guacamole_nura/
├── README.md                       # Main project documentation and status
├── base_guacamole_working.dts      # Active working device tree source for OnePlus 7 Pro
│
├── device/                         # Nura / postmarketOS package recipes
│   └── testing/
│       ├── device-oneplus-guacamole/
│       │   ├── APKBUILD            # Device package definition with OpenRC/systemd subpackages
│       │   ├── deviceinfo          # Bootimg parameters, screen resolution, offsets
│       │   ├── guacamole-chgctrl.* # Battery charging daemon, init script & conf
│       │   ├── guacamole-mpss.initd# MPSS modem bringup service
│       │   ├── 90-wifi-wowlan.conf # NetworkManager WoWLAN profile
│       │   ├── 90-ath10k-wowlan.rules # Udev wake-on-WLAN rules
│       │   ├── 10-wifi-wowlan      # Dispatcher script for WiFi wake
│       │   └── sxmo_deviceprofile* # Sxmo button profile
│       ├── firmware-oneplus-guacamole/
│       │   ├── APKBUILD            # GPU zap shader, WCN3990 & modem firmware package
│       │   └── 30-gpu-firmware.files # Initramfs early GPU firmware loader config
│       └── linux-postmarketos-qcom-sm8150/
│           ├── APKBUILD            # SM8150 mainline kernel package recipe
│           ├── config-postmarketos-qcom-sm8150.aarch64 # Kernel Kconfig
│           └── *.patch             # Hardware patches (DSC panel, UFS, LID, LLVM)
│
├── dts/                            # Upstream device tree sources
│   ├── sm8150-oneplus-guacamole.dts# Official OnePlus 7 Pro devicetree
│   └── sm8150-oneplus-common.dtsi  # Shared OnePlus 7 series SoC dtsi
│
├── firmware/                       # Firmware documentation and extraction tools
│   └── README.md                   # OTA payload firmware dumping guide
│
├── nura                            # Entrypoint for the current flow (./nura help)
├── flows/rc4/                      # Installed 7.0 kernel recipe, local-userdata build flow, tests
├── flows/k73/                      # 7.3 kernel candidate; RAM-booted for tests, not installed
├── container/                      # Containerfile for the rootless build container
├── tests/                          # Host tests for the helper scripts
├── scripts/                        # Helpers used by ./nura and the flow (see scripts/README.md)
│   ├── check_prereqs.sh            # Host packages per stage, with install hints
│   ├── fetch_inputs.sh             # Fetch/verify platform-tools, mkbootimg, avbtool, DTB tools
│   ├── prepare_temporary_dtb.py    # ABL DTBO-quarantine wrapper DTB
│   ├── fastboot_boot.sh            # fastboot boot with the ABL stall recovery
│   ├── nura_container.sh           # Run the rootless ./nura steps in a Podman container
│   ├── extract_dtb.sh              # ADB tool to extract & decompile live DTB
│   └── ramoops.sh                  # Dumps pstore logs following kernel panic
├── archive/                        # Superseded 6.17/7.0 build and boot scripts (see archive/README.md)
│
└── docs/                           # Detailed technical documentation
    ├── README.md                   # Index: what to read for which purpose
    ├── PLAN.md                     # Bringup roadmap and status
    ├── PORTING.md                  # Kernel space vs user space split, for other distributions
    ├── WORKSPACE_STATUS.md         # Authoritative record of what runs on the phone
    ├── SM8150_7_0_BRINGUP.md       # v7.0.0-sm8150 port attempt, build evidence and handoff
    └── BRINGUP_GUIDE.md            # Hardware notes and bringup walkthrough
```

The pinned `pmaports`/`pmbootstrap` baseline is not in Git: `./nura baseline`
recreates it in `.work/baseline` (or set `NURA_BASELINE_ROOT` to a preserved
workspace).

---

## Current Roadmap: Next Focus

- [ ] **Audio follow-ups** (see "Remaining audio work" in `docs/PLAN.md`):
  - Earpiece "receiver" profile and call audio routing.
  - Secondary microphones, speaker protection and default volume limits.
  - Settle on one sound server (PulseAudio vs PipeWire).
- [ ] **Wi-Fi, Bluetooth & Modem Bringup** (see "Wi-Fi, Bluetooth & Modem Bringup" in `docs/PLAN.md`):
  - Confirm WoWLAN over a full night with Wi-Fi on (the GTK-rekey wake is fixed by kernel patch `0078`).
  - With a SIM: validate registration, SMS, mobile data and calls via ModemManager (the modem is detected and the IPA data path is up).
- [ ] **Firmware decompilation** (long term): reverse-engineer the proprietary blobs listed under "Proprietary Firmware (Decompilation Targets)" towards open-source replacements, starting with the WCN3990 Wi-Fi and Bluetooth firmware.
- [ ] **Sensors**: gyro, magnetometer and compass streams verified on rc4j; validate axes/heading, proximity for calls and light response. IMU temperature remains unverified. See [live sensor evidence](docs/SENSOR_READINESS_20261114.md).
- [ ] **Camera** (see "Camera" in `docs/PLAN.md`).
- [ ] **Battery & Charging** (see "Battery & Charging" in `docs/PLAN.md`):
  - Measure charge current and temperature on PD and DCP with a partly drained battery (the diagnostic Type-C patch of the old 7.0 recipe is already gone from the rc4 recipe).
  - Warp Charge: reverse-engineer the OnePlus fast-charge MCU protocol (see "Battery & Charging" in `docs/PLAN.md`).
