# rc4 topic: reboots that end in a black screen

Status (2026-11-23): **worked around, root cause open.** Device package
`4-r22` and kernel patch `0079` (rc4r) are installed; the kernel-side bugs are
still to be fixed. Investigation notes, the three source-reading reports and
the raw evidence are local only, in `notes/reboot-hang-2026-11-23/`.

## Symptom

Some reboots (Plasma's Restart, or `systemctl reboot`) never come back: the
panel shows garbled colours, goes dark, the bootloader's orange "unlocked"
screen never appears and no USB device shows up on the host (no Linux gadget,
no fastboot, no 05c6:900e crashdump). Only a forced key reset or a power cycle
recovers it. Cold boots always work. About half of the reboots on the morning of
2026-11-23 failed.

## Two failure points

**A. Abrupt reset at the start of shutdown.** The journal ends at
"System is rebooting" / "The system will reboot now!", and the pstore console
ends a fraction of a second later, with no panic and no
"reboot: Restarting system". PM8150 PON registers (`0x8C2`, `0x8C4`, `0x8C5`)
read PS_HOLD warm reset, not a power fault, but a normal reboot looks the same
there. Seen three times; in all three the speaker amps (`tfa9874`) were
toggling for the logout sound, and in two of them the fbdev console was
re-initialising the panel at 90 Hz (KWin at 60 Hz had just exited). Usually the
phone then boots normally by itself.

**B. Hang after userspace has shut down.** systemd's shutdown completes
("Journal stopped"), then garbled panel, black, nothing. The hardware watchdog
was armed (30 s) and still did not bring the phone back, so the black screen is
most likely after a reset (bootloader stuck on a panel left in a bad state).
Seen only with the panel lit when the kernel's final shutdown began.

## What is installed

| Piece | What it does |
|---|---|
| device `4-r22`: `/etc/systemd/system.conf.d/91-nura-watchdog.conf` | `RuntimeWatchdogSec=20s`, `RebootWatchdogSec=30s`. The default 10 min reboot watchdog is beyond qcom_wdt's ~32 s limit and was rejected, so nothing was armed. |
| device `4-r22`: `/usr/lib/tmpfiles.d/91-nura-fbdev-restore.conf` | `drm_kms_helper.fbdev_emulation=N` after boot: blocks the fbdev mode restore and hotplug handling. It does **not** block the VT-restore un-blank path (`do_unblank_screen` -> `fbcon_blank` -> `drm_fb_helper_blank` -> `drm_client_modeset_dpms`), which can still re-light the panel at compositor exit (source reading of 7.0 and 7.3.8, 2026-12-07). |
| device `4-r22`: user unit `nura-panel-off-on-exit` (Plasma) | `kscreen-doctor --dpms off` when the session stops, before KWin, so the panel is off during the kernel's final shutdown. |
| kernel `0079` (rc4r, on `boot_b`) | 60 Hz is the panel's preferred mode, so the console and KWin start in the same mode and no 60 -> 90 Hz modeset happens at shutdown. |

Test results: with the panel off before the kernel's final shutdown, 9 of 9
reboots got past userspace shutdown cleanly (4 by hand, 2 through the user
unit, 3 on r22); without it, roughly half failed. That covers failure B only:
failure A struck once (10:17) with the r22 user unit installed, before the unit
had run, so r22 does not prevent A. Small samples; not proof.

## Findings from the source reading (2026-11-23)

- **The 60 and 90 Hz modes share one pixel clock** (vtotal 4704 vs 3136); a
  refresh switch changes no clock, PLL, OPP corner or bandwidth vote. The
  panel driver reads the new CRTC state at prepare (state is swapped before
  commit_tail), so its 0x20/0x30 byte was right; the 0004 handover's fallback
  suspicion does not explain the resets. What a mode change does force is a
  full panel power cycle (rails off/on, reset, about 45 DCS commands), the same
  as every DPMS-off/on. The 2026-11-21 journal had 3 resets within seconds of 24
  panel inits, all at 90 Hz.
- **Missing upstream fix in 7.0:** `dispcc-sm8250.c` (also used for SM8150) lacks
  `CLK_OPS_PARENT_ENABLE` on `disp_cc_mdss_pclk0/1_clk_src`; upstream added it
  in `acf7a91d0b0e` ("clk: qcom: dispcc-sm8250: Enable parents for pixel
  clocks"). That is the source of the boot warning
  `disp_cc_mdss_pclk0_clk_src: rcg didn't update its configuration`.
  7.3.8 already carries the fix (checked 2026-12-07; no warning in its boot
  log), so it is a backport candidate for the 7.0 line only.
- **Shutdown order hypothesis (unconfirmed):** if `apps_smmu` is shut down
  (translation bypassed) before the display, the panel's DCS off/sleep payloads
  are DMA'd through an untranslated address: garbled panel, possibly a secure
  fault. fw_devlink should order the display first; the order has not been
  observed yet because pstore loses the end of every shutdown.
- **Reboot path:** a plain reboot writes no restart reason; PSCI SYSTEM_RESET is
  the restart handler; the TCSR download-mode cookie is cleared at qcom_scm
  probe and shutdown. qcom_wdt stays armed after systemd-shutdown.
- **pstore misses the end of shutdown** even on clean reboots (ramoops
  `max_reason` defaults to OOPS, and the shutdown kmsg dump runs after
  `device_shutdown()`).

## Next steps

1. rc4s kernel (7.0 line): backport `acf7a91d0b0e`, make
   ramoops keep the shutdown log, log the panel init stages; then reboot tests.
2. Observe the device shutdown order (initcall_debug) once pstore keeps it.
3. Failure A: test whether it needs the logout sound (audio teardown) or the
   panel power cycle.
4. Force a watchdog bite on purpose to confirm it resets the SoC.

## Update (2026-12-07)

The cause is still open. Evidence: the phone's journal, two saved pstore consoles,
and the rounds run with the scripts in `flows/k73/`.

- **Power-offs and restarts both fail**, on 7.0 and on 7.3.8. They end while the
  Plasma session closes or shortly after, before the modem stops. On 6 Dec and
  7 Dec the phone then started by itself. Its pstore console had survived, so it
  was a warm reset, with no panic in the log.
- **Uptime separates the failures.** None of 28 shutdowns within 10 minutes of boot
  was cut short, and 13 of 22 later ones were. Sleeps, panel cycles, charger plugs
  and Bluetooth do not separate them. Writing to most of the free memory first did
  not make short sessions fail (0 of 9).
- **7.3.8 does not fix it.** It failed in its first power-off test, after 60 minutes,
  with the rmtfs guard pages (0081) and the larger DPU frame-event pool (0085).
- **The text console is a suspect.** Several logs end where KWin releases the display
  or logind restores the VT. In one failure the panel was initialised again 0.3 s
  after KWin had stopped; none of the 9 clean restarts after it shows that.
  `fbdev_emulation=N` blocks `drm_fb_helper_set_par()`, but the VT restore also
  calls `drm_fb_helper_pan_display()`, which is not blocked and switches the
  display on when no DRM master is active. `flows/k73/fbcon_test.sh` tests whether
  the console matters.
- **The runtime watchdog is armed**: systemd pings it on both kernels. In the 7 Dec
  power-off the next kernel started about 14 s after the last log line, which is
  early for a watchdog reset.
- **The sensor DSP is a suspect, not the proven cause.** One pstore console ends with
  a SLPI watchdog crash 1.9 s after `hexagonrpcd-sdsp` had stopped and 0.8 s after the
  modem had. Stopping that service alone, 40 minutes after boot, did nothing for five
  minutes. The restart after that failed too, so its stop during the shutdown is not
  needed for a failure. That journal ends at the point of failure A, but the phone
  stayed black as in failure B.
- **The journal and the pstore console both end too early.** In the reset of 21:55 (after
  24 minutes) the journal ends at "Stopping User Login Management" and the pstore
  console 2.1 s before the last heartbeat. The pmsg recording (`shutdown_stream.py`)
  goes on: rmtfs stops, the modem is stopped 0.8 s later, and the last heartbeat comes
  0.10 s after that, with the sensor DSP still `running`. So "before the modem stops"
  above is not established for the other failures; the 20:45 one has the same journal
  ending. In the console that ends with the SLPI crash, the modem had stopped as well.
- **New suspect: the modem's power rail.** `guacamole-mss-release` drops the AP's vote
  on `mss.lvl` at every boot (since rc4o), so nothing holds the rail once the modem is
  stopped. Every boot in the phone's journal had it, so there is no comparison yet, and
  it does not explain the link to uptime. `flows/k73/rail_hold.sh` votes for the rail
  again just before the modem stops. **Not enough** (8 Dec): of two restarts after 50 and
  40 minutes, the first was reset anyway. Its recording shows the vote (corner 9), the
  start of the modem stop 0.33 s later and the last heartbeat 0.86 s after that, about
  when a modem stop completes.
- **Holding the sensor DSP's power domains is not enough either** (8 Dec, 7.3.8 with patch
  `0090` and the rail held): of three restarts after about 40 minutes, two were reset. The
  last heartbeats came 0.83 s and 0.20 s after the modem stop began. The second is too
  early for a completed modem stop (about 0.8 s), so the reset can come during it.
- **New suspect: Wi-Fi going down while the modem stops.** The WLAN firmware runs on the
  modem. In all four pmsg recordings that reach the modem stop, `wlan0` deauthenticates within 40 ms of its
  start. Clean restarts overlap the same way, so the overlap alone does not decide it.
  In the clean one of 8 Dec ath10k ran into WMI timeouts and the modem stop took 11 s.
  `flows/k73/wifi_first.sh` takes Wi-Fi down 3 s before the modem stops.
  The first five long restarts with it (52 minutes once, 40 minutes four times) were clean.
  Without it, 10 of 15 sessions above 33 minutes were reset. Promising, more rounds are needed.
- **A cut-short shutdown can be followed by starts that stay black** (8 Dec, once): the
  bootloader screen, a short garbled picture, then nothing, also after a forced restart.
  Neither start left a journal. Powering off from the fastboot menu fixed it.
- **A failed start can also follow a clean shutdown** (8 Dec, 7.3.8, start `e9cf16a6`). It is the
  first one with a log. The whole phone ran very slowly: the journal started after 2008 s, and
  systemd-timesyncd used 10.4 s of CPU time without finishing its start (0.26 s in 4 hours
  normally). Every frame timed out (`frame done timeout`, `vblank wait timed out`). systemd armed
  the 20 s watchdog after 46 minutes, could not serve it, and the watchdog reset the phone; the
  next start was normal. The first 2008 s are not in the log, so the cause is open: CPU clock,
  memory or bus speed are candidates, and the display errors may only be a consequence.
  It is not known if the earlier black starts were the same.
- **Ruled out:** the 75-80% charge window. Failures also came while charging and with no
  cable, and clean sessions with charging paused.
- **Grading:** the round scripts read the journal only. A hang after "Journal
  stopped" (failure B) still counts as clean. `phone_rounds.py` notes a slow or black start
  in between from the hardware clock.
