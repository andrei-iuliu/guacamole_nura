# Kernel 7.3 (rc5), test image on the phone, not installed

Mainline 7.3.8 for the OnePlus 7 Pro. Release `7.3.8-sm8150-guacamole-rc5`.
The phone and the `./nura build` flow still use the 7.0 kernel in `flows/rc4`;
nothing there depends on this folder.

Since 16 Dec 2026 the phone uses the test image below, built from this recipe up to `0110`
(the camera fix; `0109` is not used); earlier on 16 Dec, the image up to `0108` (the microphone
fix); from 15 Dec, the image up to `0105` (deep sleep with the ADSP on); before,
from 9 Dec, the image with `0090` and `0091`.
Each was booted from RAM first. No 7.3 package is installed.

```
mkdir -p local/sources    # put linux-7.3.8.tar.xz from kernel.org here
./nura kernel73 --optional venus
scripts/nura_container.sh kernel73 --optional venus    # the same, in the container
```

Output: `.work/k73/kernel-output/` (`Image`, and `kernel-package/` with the
modules and DTBs). With the container, `.work` and `local` are on the build disk.

## RAM-only test

`flows/k73/test_image.sh PHONE_INITRAMFS` packs `.work/k73/test-image/boot.img`
from that build and the phone's own `/boot/initramfs`. The 7.3 modules travel in
the image and are mounted in memory, so nothing is installed. Boot it with
`scripts/fastboot_boot.sh`; a reboot returns to what `boot_b` holds. Restart tests need the
image on `boot_b` itself (flashed after a RAM boot); the way back is the rc4 boot image. Do not install or
upgrade a kernel package while the test kernel runs.

The image has a 4 MiB kernel log buffer and `start_check.sh`: each start writes two `k73-start`
lines (processor and memory speed) to the kernel log, and a slow start is saved in
`/var/log/nura-start/` on the phone.

`/boot/boot.img` on the phone is not a copy of `boot_b` (other cmdline). Dump
`boot_b` itself before the first flash.

## Sleep and power-off tests

- `icc_check.sh` runs on the phone as any user: has every interconnect provider dropped its boot
  votes (`state_synced`)? If not, it names the consumers that have no driver. Run it after every new
  kernel or device tree.
- `sleep_test.sh` runs on the phone as root: `rehearse` (pm_test levels) or
  `real` (timed s2idle). On 7.0, 3 of 40 logged sleeps never woke.
- `poweroff_round.sh BOOT_IMG LOG_DIR` runs on the host, once per power-off. It
  boots the image from RAM and grades the power-off before it. On 7.0, 2 of 5
  were cut short while the Plasma session closed, and the 6 Dec one was a warm
  reset. Turn the phone off from its power menu, in some rounds on a charger and
  in others unplugged, and watch for a minute whether it stays off.
- `restart_rounds.sh LOG_DIR [ROUNDS] [WAIT_S] [fill|nofill]` runs on the host and
  restarts the installed system again and again. Restarts are cut short as well, on
  7.0 and 7.3, but only after more than 10 minutes of uptime.
- `fbcon_test.sh install|remove` runs on the phone as root. It takes the text
  console off the display in every other boot, to test it as the cause.
  One of the failures came with it off, so it is not the only cause.
- `suspects_test.sh install|remove|status` runs on the phone as root. It takes the GPU
  power-down, the shutdown splash, the speaker amplifiers and the text console out of
  every boot at once. No sound until `remove` and a restart.
  The first round was cut short anyway (7 Dec), so none of them is the only cause.
- `stop_test.sh install|remove|status` runs on the phone as root. 40 minutes after each
  boot it stops the sensor, tuning and modem services one by one without a shutdown,
  to see if one of them causes the reset.
  On 7 Dec the phone survived all five stops after 40 minutes. The restart 2 minutes
  later still hung black; the journal ends at "The system will reboot now!".
- `sensor_keep.sh install|remove|status` runs on the phone as root and keeps the file
  server of the sensor DSP running through shutdown. A candidate fix, not tested yet.
- `rail_hold.sh install|remove|status` runs on the phone as root and votes for the
  modem's power rail again before the modem stops at shutdown. A recorded reset ended
  0.1 s after that stop. Not enough: the first of two long rounds was reset anyway (8 Dec).
- `wifi_first.sh install|remove|status` runs on the phone as root and takes Wi-Fi down 3 s
  before the modem stops at shutdown, to test if their overlap causes the resets.
- `phone_rounds.py start [ROUNDS] [UPTIME_S]|stop|status` runs the restart test on the phone alone,
  as the normal user and without a computer. Results: `~/nura-rounds/results.txt`.
- `drain.py start LABEL [MINUTES]|stop|status` measures the battery drain with the screen off, on the
  phone alone: unplugged, or plugged in while the charge window pauses charging.
- `shutdown_stream.py` sends the log and a heartbeat over USB until the phone stops:
  `install` on the phone as root, `receive FILE` on the computer. Journal lines arrive
  about 0.3 s late, kernel lines at once. It also writes to `/dev/pmsg0`; after a warm
  reset the copy is in `/var/lib/shutdown-stream` on the phone.

## Patches

- `0000-*`: the parts of the 7.0 fork that guacamole needs (device tree, IPA
  v4.1, sound card driver, charger driver).
- `0004`-`0079`: the rc4 patches under their rc4 numbers.
- `0080`-`0091`: new for 7.3. Each header gives the reason. `0090` (sensor DSP rails held until
  it stops) was a test against the shutdown resets. It did not stop them, and its votes at the
  highest level keep `lcx`/`lmx` up in the RPMh sleep set, so it moved to `optional/slpirails`. `0091` (display reset at start) is a test as well;
  it has booted (no SMMU faults at the takeover any more), its effect on slow starts is not judged yet. The wake-up for calls
  and SMS (`0088`) is off until `power/wakeup` of the modem's IPCRTR device is enabled.
- `0092`-`0098`: deep sleep. Without `sync_state` in the sm8150 interconnect driver every bus and
  the memory keep their boot votes, also asleep (the RPMh stats showed no AOSS, CX or DDR sleep in
  15 h). `0092` (QUP) and `0093` (UFS) add the votes these devices lacked, in the form sdm845,
  sc8180x and sm8250 use; `0094` disables the crypto node, which has no driver and would block
  `sync_state`; `0095` adds `sync_state`; `0096` makes the CPU memory vote active-only (as sdm845
  and sc8180x), so it leaves the sleep set; `0097` keeps CO0, SH3, SN2, SN3 and SN15 alive as
  sc8180x does (without it the phone hung at `sync_state`; the node-by-node drop of
  `optional/iccstep` froze it right after CO0). When a newer kernel brings any of them upstream
  the patch stops applying: drop it then. `0098` disables the codec's SoundWire master, unused
  on this board (no WSA881x): while it runs, wcd934x leaves `LN_BB_CLK2` enabled, which votes
  the XO buffer in the sleep set. The AOSS/CX/DDR counters in `/sys/kernel/debug/qcom_stats`
  are the check. Booted from RAM on 10 Dec (k73f): every provider syncs, suspend and resume
  are clean, sound and sensors work, the suspended current dropped, but those counters still
  read 0, also with the ADSP stopped.
- `0099`-`0101`: deep sleep, continued. `0099` (UFS) and `0100` (DSI PHY) fix clock leaks that
  kept `bi_tcxo`, and with it the crystal, voted in the sleep set. `0101` routes the PMIC
  interrupt through the PDC: in deep sleep only PDC interrupts wake the SoC, so without it the
  power key, the cable and the RTC alarm could not end one. With all three, a RAM test on
  11 Dec with the ADSP node disabled reached deep sleep for the first time: over a 300 s
  suspend the AOSS, CX and DDR counters rose by about 7870 each (230-260 s in total) and the RTC
  alarm woke the phone. The ADSP is the blocker left: from about 40 s after boot it never
  sleeps, and stopping it at runtime does not release its votes. The sensor DSP waking about
  26 times a second ends each deep sleep early.
- `0103`-`0105`: deep sleep with the ADSP on, and sound. `0103` keeps the SLIMbus controller
  runtime-resumed while a stream runs, `0104` removes the NGD channels when a stream stops (the
  ADSP kept the bus running after the first stream); with both, the ADSP sleeps again after
  playback. That exposed a silent watchdog reset in the first minutes after boot: with the boot
  floors gone (`0095`), the ADSP asleep and the display scanning out, a DDR frequency change
  stalls the SoC. It never happened with the screen off, and in the tests of 14 and 15 Dec
  every DDR floor below the top step (1017 to 1804 MHz) still reset, so it is not a bandwidth
  shortage. `0105` raises the DPU's DDR peak vote (`min_dram_ib`) on sm8150 to the top step,
  2092 MHz, while the display is on; with the screen off the display votes nothing. RAM test of
  this recipe on 15 Dec: 3 of 3 screen-on runs clean (the same setup without `0105` reset in 2
  of 3); over about 15 min unplugged with the screen off the AOSS, CX and DDR counters rose by
  about 10800 each (316-356 s in total), with no reset; the speakers play. The root cause of the
  stall is not known: drop `0105` once it is, and measure its screen-on power cost.
- `0106`-`0107`: the kernel side of call audio. `0106` is the q6voice series (MVM, CVS and CVP
  services, the `VoiceMMode1` front end, CVD 2.3 init) from sdm845-mainline `sdm845/7.1-dev`,
  without its internal MI2S ports (7.3 has `LPI_MI2S_*`), TDM ports and q6asm hack. `0107` adds
  the services and the voice DAI link to the DT. Without userspace (q6voiced, a Voice Call UCM
  verb) nothing uses them. Tested 15 Dec: the call downlink plays on both speakers; the uplink is
  silent because nothing starts the codec's SLIMbus TX stream (q6voiced only prepares the PCMs).
- `0108`: the microphone. The WCD9340's digital core ignores register writes while MCLK is off,
  and nothing on the capture path asked for MCLK; the SoundWire master held it until `0098`
  disabled it, so from then on the mic recorded zeros. Mainline 7.4 keeps MCLK (and the codec's
  extclk, LN_BB_CLK2) on from probe. `0108` instead makes the capture AIFs depend on MCLK and
  replays the cached digital-core registers (`0x0a01`-`0x0fff`, as the downstream driver does)
  when the clock starts, so the clocks are off when nothing records. RAM test 16 Dec: the mic
  records, the extclk and MCLK are off when idle, and the share of suspended time spent in deep
  sleep was 67-72% (74% without the fix, 64% with mainline's always-on clock; all short
  suspends, so these do not separate the two designs).
- `0110`: the cameras. The camera clock controller votes low_svs on MMCX and the camera makes no
  other MMCX vote, while the IFE runs at up to 950 MHz and the CSID at 600 MHz. With the screen on
  the display holds MMCX up; turning it off during a stream froze the camera at once and reset the
  phone a few seconds later (empty pstore), and a stream started with the screen off failed with a
  CSID reset timeout. `0110` makes camcc vote turbo; genpd drops the vote when camcc runtime-suspends,
  so it is held only while camera clocks are prepared. RAM test 16 Dec: screen off mid-stream 3 of 3
  and a start with the screen off 1 of 1 ran 900 frames at 30 fps; idle, camcc is suspended with a
  0 vote. Holding DDR at its top step while streaming did not help (tested, not kept).
- `optional/iccstep`: debug only. With `icc_step_ms=N` on the command line `sync_state` drops the
  boot votes one node at a time and logs each (`icc-step: dropped ...`); after a hang the last
  line names the node. Never for a normal build.
- `optional/venus`: the video codec set. `0050` is new.
- `optional/slpirails`: the former `0090`, kept for comparison. Not for normal builds: it blocks RPMh sleep.

Not carried over from rc4: `0001`-`0003` and `0064` (dropped in the port),
`0068`-`0071` (already in 7.3).

Config: the rc4 config after `olddefconfig`. The Qualcomm crypto engine
(`CRYPTO_DEV_QCE`) is gone because mainline marks it broken.

## Rules

- Keep the 7.0 charger driver (`0000-6`). The 7.3 one has other float-voltage
  constants. On the first boot, read back `0x1070`, `0x1061` and `0x1370` before
  you leave the phone on a charger (expected 75 and 60 decimal, and the input limit in
  50 mA steps: 10 on a USB 2 port, 18 on USB 3).
- Keep the release different from rc4. Both module trees can then be installed,
  and the 7.0 boot image stays the way back.
- Test in RAM with `scripts/fastboot_boot.sh` before any flash.

Checks: `python3 -m unittest discover -s flows/k73/tests`
