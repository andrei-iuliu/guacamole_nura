#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Record the end of a shutdown live over the USB network.

The journal and ramoops lose the last moments of a cut-short shutdown. This sends
the kernel log, the journal and a heartbeat every 50 ms to the computer until the
phone stops, so the last packet tells when that was. The USB network goes down
about 0.1 s before some resets, so all of it also goes to /dev/pmsg0, which survives
a warm reset (not a forced one). The next boot copies it to /var/lib/shutdown-stream.

  computer: shutdown_stream.py receive FILE [BIND_ADDR]   (default 172.16.42.2)
  phone:    shutdown_stream.py install | remove (root), status, send [SECONDS]
"""
import glob, os, select, shutil, socket, subprocess, sys, time

HOST, PORT = "172.16.42.2", 5515
PHONE = "172.16.42.1"
PROG = "/usr/local/libexec/shutdown-stream"
KEEP = "/var/lib/shutdown-stream"
UNIT = "/etc/systemd/system/shutdown-stream.service"
UNIT_TEXT = f"""[Unit]
Description=Test: send the log and a heartbeat to the computer
DefaultDependencies=no
After=sysinit.target basic.target systemd-pstore.service
SurviveFinalKillSignal=yes
[Service]
ExecStart=/usr/bin/env python3 {PROG} send
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
"""


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return "?"


def keep_pstore():
    """Copy the logs that survived the last reset, readable without root."""
    os.makedirs(KEEP, exist_ok=True)
    for f in glob.glob("/var/lib/systemd/pstore/*-ramoops-*"):
        stamp = time.strftime("%m%d-%H%M%S", time.localtime(os.stat(f).st_mtime))
        to = f"{KEEP}/{stamp}-{os.path.basename(f)}"
        if not os.path.exists(to):
            shutil.copy2(f, to)
            os.chmod(to, 0o644)


def send(seconds):
    pmsg = None
    if os.geteuid() == 0:
        keep_pstore()
        pmsg = os.open("/dev/pmsg0", os.O_WRONLY)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setblocking(False)
    seq = 0

    def out(kind, text):
        nonlocal seq
        seq += 1
        data = f"{seq} {time.monotonic():.3f} {kind} {text}".encode()[:1400]
        for put in (lambda: sock.sendto(data, (HOST, PORT)),
                    lambda: pmsg is not None and os.write(pmsg, data + b"\n")):
            try:
                put()
            except OSError:
                pass  # cable out or network down: keep going

    boot = read("/proc/sys/kernel/random/boot_id")[:8]
    base = "/sys/class/remoteproc/"
    states = {read(base + r + "/name"): base + r + "/state" for r in sorted(os.listdir(base))}
    kmsg = os.open("/dev/kmsg", os.O_RDONLY | os.O_NONBLOCK)
    os.lseek(kmsg, 0, os.SEEK_END)
    jr = subprocess.Popen(["journalctl", "-f", "-n", "0", "-o", "short-monotonic", "--no-pager",
                           "--no-hostname"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    jfd = jr.stdout.fileno()
    os.set_blocking(jfd, False)
    poll = select.poll()
    poll.register(kmsg, select.POLLIN)
    poll.register(jfd, select.POLLIN)
    rest, last, beat = b"", None, 0.0
    end = time.monotonic() + seconds if seconds else None
    while end is None or time.monotonic() < end:
        for fd, ev in poll.poll(50):
            if fd == kmsg:
                for _ in range(200):
                    try:
                        out("K", os.read(kmsg, 8192).decode(errors="replace").split("\n")[0])
                    except BlockingIOError:
                        break
                    except BrokenPipeError:
                        out("X", "kernel records lost")
            else:
                try:
                    data = os.read(jfd, 65536)
                except BlockingIOError:
                    continue
                if not data:
                    out("X", "journalctl ended")
                    poll.unregister(jfd)
                    continue
                *lines, rest = (rest + data).split(b"\n")
                for l in lines:
                    out("J", l.decode(errors="replace"))
        if time.monotonic() - beat >= 0.05:
            beat = time.monotonic()
            out("H", boot)
            now = " ".join(f"{n}={read(p)}" for n, p in states.items())
            if now != last:
                last = now
                out("S", now)
    jr.terminate()


def receive(path):
    """Write all packets; heartbeats only around gaps and as a summary line."""
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind((HOST if len(sys.argv) < 4 else sys.argv[3], PORT))
    sock.settimeout(1)
    last = seq = None
    quiet = True
    with open(path, "a", buffering=1) as f:
        while True:
            try:
                data, addr = sock.recvfrom(2048)
            except socket.timeout:
                if not quiet:
                    quiet = True
                    f.write(f"{time.strftime('%T')} SILENT after packet: {last}\n")
                continue
            if addr[0] != PHONE:
                continue
            text = data.decode(errors="replace")
            n = int(text.split(" ", 1)[0])
            if quiet:
                f.write(f"{time.strftime('%T')} PACKETS again: {text}\n")
            elif n != seq + 1:
                f.write(f"{time.strftime('%T')} LOST {n - seq - 1} packets\n")
            quiet, last, seq = False, text, n
            if text.split(" ", 3)[2] != "H":
                f.write(f"{time.strftime('%T')} {text}\n")


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd in ("install", "remove") and os.geteuid():
        sys.exit("run as root")
    if cmd == "install":
        keep_pstore()
        os.makedirs(os.path.dirname(PROG), exist_ok=True)
        with open(__file__) as s, open(PROG, "w") as d:
            d.write(s.read())
        with open(UNIT, "w") as f:
            f.write(UNIT_TEXT)
        subprocess.run(["systemctl", "daemon-reload"], check=True)
        subprocess.run(["systemctl", "enable", "shutdown-stream.service"], check=True)
        os.sync()
        print("installed; it runs from the next boot")
    elif cmd == "remove":
        subprocess.run(["systemctl", "disable", "--now", "shutdown-stream.service"])
        for p in (UNIT, PROG):
            if os.path.exists(p):
                os.remove(p)
        subprocess.run(["systemctl", "daemon-reload"], check=True)
        os.sync()
        print("removed")
    elif cmd == "status":
        subprocess.run(["systemctl", "is-active", "shutdown-stream.service"])
    elif cmd == "send":
        send(float(sys.argv[2]) if len(sys.argv) > 2 else 0)
    elif cmd == "receive" and len(sys.argv) > 2:
        receive(sys.argv[2])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
