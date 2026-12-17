# docs/

What to read for which purpose. Everything is also reachable from the
[repository README](../README.md); the [workspace status](WORKSPACE_STATUS.md)
records what runs on the phone now (the installed system is the 7.0 kernel).

- **Project overview and what works:** [README.md](../README.md).
- **Specifications, the detailed support table, board quirks and firmware
  sources:** [HARDWARE_NOTES.md](HARDWARE_NOTES.md).
- **What is installed on the phone, newest first:** [WORKSPACE_STATUS.md](WORKSPACE_STATUS.md).
- **Fresh install, step by step:** [INSTALL.md](../INSTALL.md).
- **Build environment, variables, retry paths, kernel upgrades:**
  [BUILD_ENVIRONMENT.md](BUILD_ENVIRONMENT.md).
- **Conventions for working in this repository (agent guide):**
  [CLAUDE.md](../CLAUDE.md).
- **Roadmap and history by phase:** [PLAN.md](PLAN.md).
- **What a port to another distribution needs:** [PORTING.md](PORTING.md).
- **The installed 7.0 kernel flow (rc4):** [flows/rc4/README.md](../flows/rc4/README.md);
  its patch map is [KERNEL_PATCHES.md](KERNEL_PATCHES.md).
- **Per-subsystem write-ups (suspend, sensors, venus, Wi-Fi WoWLAN, reboot
  hang and the rest):** [flows/rc4/topics/](../flows/rc4/topics/).
- **The 7.3 kernel candidate (RAM-tested only, not installed):**
  [flows/k73/README.md](../flows/k73/README.md).
- **Superseded build and boot scripts:** [archive/README.md](../archive/README.md).

Dated records (feasibility studies, bring-up reports, per-candidate
evidence) describe the state when they were written. The rc1-rc3 records
(`NURA_RC1/2/3*.md`), the rear-camera delivery set (`CAMERA_DELIVERY.md`,
`WORKING_CAMERA_CHECKPOINT.md`, `DELIVERY_LIFECYCLE.md`,
`DIAGNOSTIC_PROTOCOL.md`, `CCI_PROBE_FAULT.md`), `NURA_ROOTFS_BUILD.md`
(6.17 era), `LIVE_BASELINE.md` and `DUALBOOT_FEASIBILITY.md` document
superseded setups: read them as history, not as current instructions.
