#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Restart test that runs on the phone alone, without a computer.

Runs as the normal user, no password needed:
  phone_rounds.py start [ROUNDS] [UPTIME_S]   default 3 rounds, restart 2400 s after boot
  phone_rounds.py stop | status

A user service waits until the phone has been up for UPTIME_S and the screen is off,
restarts it through Plasma as restart_rounds.sh does, and grades that restart from the
journal after the next boot. It ends after ROUNDS, at the first failure, below 40 %
battery, with Wi-Fi off or after an unexpected restart. Results and logs are in
~/nura-rounds. With shutdown_stream.py installed, the recording of a reset is in
/var/lib/shutdown-stream. A round also notes a SLOW START when the phone needed more than
3 minutes besides this boot, by the hardware clock: a black start in between, which may
leave no journal. The test goes on after one. A phone that stays black needs a forced restart by hand.
"""
import glob, json, os, subprocess, sys, time

DIR = os.path.expanduser("~/nura-rounds")
STATE = DIR + "/state.json"
UNIT = "nura-rounds.service"
UNIT_FILE = os.path.expanduser("~/.config/systemd/user/" + UNIT)
UNIT_TEXT = f"""[Unit]
Description=Test: restart the phone and grade each restart
[Service]
ExecStart=/usr/bin/env python3 {DIR}/phone_rounds.py run
[Install]
WantedBy=default.target
"""
MIN_BATTERY = 40
RTC = "/sys/class/rtc/rtc0/since_epoch"
SLOW_START = 180


def read(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default


def verdict(log):
    """Same rules as poweroff_round.sh verdict, for restarts."""
    if "Reached target System Reboot" in log and "Journal stopped" in log:
        return "clean"
    if "System is rebooting" in log or "reboot requested" in log or "Reached target System Reboot" in log:
        return "CUT SHORT"
    return "NO RESTART IN THE LOG"


def start_note(armed_rtc, rtc, up):
    """Time between the restart request and this boot, from the hardware clock."""
    if not armed_rtc or rtc - armed_rtc < up - 5:
        return "start time unknown"  # no clock, or it was reset by a power loss
    gap = rtc - armed_rtc - up
    return f"SLOW START, {gap / 60:.0f} min" if gap > SLOW_START else f"next start after {gap:.0f} s"


def after_boot(state, boot, log_of, rtc=0, up=0):
    """Update the state for this boot. Returns the lines to note."""
    notes = []
    if state["armed"] and state["armed"] != boot:
        result = verdict(log_of(state["armed"]))
        state["done"] += 1
        state["bad"] += result != "clean"
        start = start_note(state.get("rtc", 0), rtc, up)
        state["slow"] = state.get("slow", 0) + start.startswith("SLOW")
        notes.append(f"round {state['done']}: {result}; {start}; {state['info']} ({state['armed']})")
        if state["bad"]:
            state["end"] = "a restart failed"
        elif state["done"] >= state["rounds"]:
            state["end"] = "all rounds done"
    elif state["armed"]:
        state["end"] = "the phone did not restart when asked"
    elif state["boot"] != boot:
        state["end"] = "the phone restarted without being asked"
    state["armed"], state["boot"] = "", boot
    return notes


def save(state):
    with open(STATE + ".new", "w") as f:
        json.dump(state, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(STATE + ".new", STATE)
    os.sync()


def note(text):
    line = time.strftime("%F %T ") + text
    print(line, flush=True)
    with open(DIR + "/results.txt", "a") as f:
        f.write(line + "\n")


def run_cmd(*cmd, timeout=60):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=timeout)


def boot_id():
    return read("/proc/sys/kernel/random/boot_id").replace("-", "")


def uptime():
    return float(read("/proc/uptime").split()[0])


def journal(boot):
    text = run_cmd("journalctl", "-b", boot, "-n", "1500", "--no-pager", "-o", "short-precise",
                   timeout=300).stdout.decode(errors="replace")
    with open(f"{DIR}/{boot}.log", "w") as f:
        f.write(text)
    return text


def finish(state):
    note(f"END: {state['end']}; {state['done']} of {state['rounds']} rounds, {state['bad']} failed, "
         f"{state.get('slow', 0)} slow starts")
    save(state)
    run_cmd("systemctl", "--user", "disable", UNIT)
    try:
        run_cmd("notify-send", "Restart test finished",
                f"{state['done']} rounds, {state['bad']} failed: {state['end']}")
    except (OSError, subprocess.TimeoutExpired):
        pass


def run():
    state = json.loads(read(STATE, "{}"))
    if not state or state["end"]:
        return
    boot = boot_id()
    for line in after_boot(state, boot, journal, int(read(RTC, "0")), uptime()):
        note(line)
    save(state)
    while not state["end"]:
        left = state["wait"] - uptime()
        if left > 0:
            time.sleep(left)
            continue
        if read("/sys/class/drm/card0-DSI-1/enabled") == "enabled":
            time.sleep(60)  # someone is using the phone
            continue
        battery = int(read(glob.glob("/sys/class/power_supply/bq27411*/capacity")[0], "0"))
        if battery < MIN_BATTERY:
            state["end"] = f"battery at {battery} %"
        elif read("/sys/class/net/wlan0/operstate") != "up":
            state["end"] = "Wi-Fi is off"
        elif run_cmd("pgrep", "plasmashell").returncode:
            state["end"] = "the desktop is not running"
        if state["end"]:
            break
        state["info"] = f"{os.uname().release}, up {uptime():.0f} s, battery {battery} %"
        state["armed"], state["rtc"] = boot, int(read(RTC, "0"))
        save(state)
        run_cmd("busctl", "--user", "call", "org.kde.Shutdown", "/Shutdown", "org.kde.Shutdown",
                "logoutAndReboot")
        time.sleep(300)
        after_boot(state, boot, journal)  # still here
    finish(state)


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "run":
        run()
    elif cmd == "start":
        os.makedirs(DIR, exist_ok=True)
        os.makedirs(os.path.dirname(UNIT_FILE), exist_ok=True)
        run_cmd("systemctl", "--user", "stop", UNIT)
        me = os.path.realpath(__file__)
        if me != os.path.realpath(DIR + "/phone_rounds.py"):
            with open(me) as src, open(DIR + "/phone_rounds.py", "w") as dst:
                dst.write(src.read())
        with open(UNIT_FILE, "w") as f:
            f.write(UNIT_TEXT)
        state = {"rounds": int((sys.argv[2:] or [3])[0]), "wait": int((sys.argv[3:] or [2400])[0]),
                 "done": 0, "bad": 0, "armed": "", "info": "", "end": "", "boot": boot_id()}
        save(state)
        note(f"START: {state['rounds']} rounds, restart {state['wait']} s after boot")
        run_cmd("systemctl", "--user", "daemon-reload")
        subprocess.run(["systemctl", "--user", "enable", "--now", UNIT], check=True)
    elif cmd == "stop":
        subprocess.run(["systemctl", "--user", "disable", "--now", UNIT])
        state = json.loads(read(STATE, "{}"))
        if state and not state["end"]:
            state["end"] = "stopped by hand"
            save(state)
            note("END: stopped by hand")
    elif cmd == "status":
        print("service:", run_cmd("systemctl", "--user", "is-active", UNIT).stdout.decode().strip())
        print(read(DIR + "/results.txt", "no results"))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
