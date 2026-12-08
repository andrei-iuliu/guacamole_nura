#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Measure the battery drain with the screen off, on the phone alone.

As the normal user:
  drain.py start LABEL [MINUTES]   default 60; then turn the screen off
  drain.py stop | status

The phone may be unplugged, or plugged in while guacamole-chgctrl pauses charging. For a
long plugged-in run, lower the charge window first, for example
"sudo guacamole-chgctrl limit 45 50", and set it back afterwards ("limit 75 80").
A cable keeps parts of USB awake, more so from a computer than from a charger. So compare
plugged-in runs only with each other (same source), and check one against an unplugged run.

Counting starts after the screen has been off for 7 minutes, when the screen-off power
saving is active. A reading every 5 minutes checks that the phone does not charge and the
screen stays off; otherwise the run is marked INVALID. charge_now has steps of 1 mAh, so
use 60 minutes or more to see a difference of a few mA. Results: ~/nura-drain/results.txt.
"""
import glob, os, subprocess, sys, time

DIR = os.path.expanduser("~/nura-drain")
UNIT = "nura-drain"
SETTLE, STEP, MIN_BATTERY = 420, 300, 40


def read(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default


def problem(source, status, screen):
    """Why this moment cannot count, or an empty string. source: /run/guacamole/charger"""
    if screen != "disabled":
        return "screen on"
    if source.split(" ")[0] not in ("", "none") and "input suspended" not in source:
        return "plugged in and charging is not paused"
    if status != "Discharging":
        return f"battery status {status or 'unknown'}"
    return ""


def result(samples, full):
    """samples: (seconds, charge in uAh); returns mAh, mA and % per hour."""
    hours = (samples[-1][0] - samples[0][0]) / 3600
    used = (samples[0][1] - samples[-1][1]) / 1000
    return used, used / hours, used * 1000 / full * 100 / hours


def interrupts(text):
    """Total per line of /proc/interrupts over all CPUs."""
    lines = text.split("\n")
    cpus, out = len(lines[0].split()), {}
    for line in lines[1:]:
        f = line.split()
        if f:
            out[f[0] + " " + " ".join(f[cpus + 1:])] = sum(int(x) for x in f[1:cpus + 1] if x.isdigit())
    return out


def processes():
    out = {}
    for p in glob.glob("/proc/[0-9]*/stat"):
        s = read(p)
        if s:
            f = s[s.rindex(")") + 2:].split()
            out[p.split("/")[2] + " " + s[s.index("(") + 1:s.rindex(")")]] = int(f[11]) + int(f[12])
    return out


def top(title, before, after, scale):
    rates = sorted(((n - before.get(k, 0)) / scale, k) for k, n in after.items())[::-1][:15]
    return [title] + [f"  {r:8.2f}  {k}" for r, k in rates if r > 0.01]


def say(text):
    print(text, flush=True)
    with open(DIR + "/results.txt", "a") as f:
        f.write(time.strftime("%F %T ") + text + "\n")


def run(label, minutes):
    gauge = glob.glob("/sys/class/power_supply/bq27411*")[0]
    now = lambda: time.clock_gettime(time.CLOCK_BOOTTIME)
    check = lambda: problem(read("/run/guacamole/charger"), read(gauge + "/status"),
                            read("/sys/class/drm/card0-DSI-1/enabled"))
    quiet, give_up = None, now() + 3600
    while quiet is None or now() - quiet < SETTLE:
        bad = check()
        quiet = None if bad else quiet or now()
        if bad and now() > give_up:
            return say(f"{label}: not started within an hour: {bad}")
        time.sleep(30)
    full = int(read(gauge + "/charge_full"))
    sample = lambda: (now(), int(read(gauge + "/charge_now")))
    samples, irq, cpu, bad = [sample()], interrupts(read("/proc/interrupts")), processes(), ""
    awake = time.monotonic()
    end = samples[0][0] + minutes * 60
    while not bad and now() < end:
        time.sleep(max(1, min(STEP, end - now())))
        samples.append(sample())
        bad = check()
        if not bad and samples[-1][1] > samples[-2][1] + 2000:
            bad = "the charge went up"
        if not bad and int(read(gauge + "/capacity", "0")) < MIN_BATTERY:
            break
    awake = time.monotonic() - awake
    secs = samples[-1][0] - samples[0][0]
    used, ma, pct = result(samples, full)
    source = read("/run/guacamole/charger").split(" ")[0] or "none"
    say(f"{label}: {'INVALID (' + bad + '), ' if bad else ''}{ma:.0f} mA, {pct:.2f} %/h, {used:.0f} mAh in "
        f"{secs / 60:.0f} min, awake {100 * awake / secs:.0f} %, cable: {source}, {os.uname().release}")
    name = "".join(c if c.isalnum() or c in "-_" else "_" for c in label)
    with open(time.strftime(f"{DIR}/%m%d-%H%M-{name}.txt"), "w") as f:
        f.write("\n".join(["charge (s, uAh): " + " ".join(f"{t - samples[0][0]:.0f},{c}" for t, c in samples)]
                + top("interrupts per second", irq, interrupts(read("/proc/interrupts")), secs)
                + top("CPU, % of one core", cpu, processes(), secs * os.sysconf("SC_CLK_TCK") / 100)) + "\n")
    subprocess.run(["notify-send", "Battery measurement finished", f"{label}: {ma:.0f} mA, {pct:.1f} %/h"], check=False)


def main():
    cmd, args = (sys.argv[1:] or [""])[0], sys.argv[2:]
    if cmd in ("start", "run") and args:
        minutes = int((args[1:] or [60])[0])
        if not 10 <= minutes <= 1440:
            sys.exit("MINUTES must be 10 to 1440")
        os.makedirs(DIR, exist_ok=True)
        if cmd == "run":
            return run(args[0], minutes)
        if subprocess.run(["systemctl", "--user", "is-active", "-q", "nura-rounds"]).returncode == 0:
            sys.exit("the restart test is running; wait for it or stop it first")
        subprocess.run(["systemd-run", "--user", "--collect", "--unit=" + UNIT, "/usr/bin/env", "python3",
                        os.path.realpath(__file__), "run", args[0], str(minutes)], check=True)
        print("started; turn the screen off")
    elif cmd == "stop":
        subprocess.run(["systemctl", "--user", "stop", UNIT])
    elif cmd == "status":
        subprocess.run(["systemctl", "--user", "is-active", UNIT])
        print(read(DIR + "/results.txt", "no results"))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
