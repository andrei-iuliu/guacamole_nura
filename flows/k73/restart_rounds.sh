#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Restart the phone again and again from the host and grade each restart.
#
#   flows/k73/restart_rounds.sh LOG_DIR [ROUNDS] [WAIT_S] [fill|nofill]
#
# Works on the installed system; nothing is installed or flashed. Restarts go
# through Plasma, as from its menu, so no password is needed. "fill" first writes
# to most of the free memory and frees it again; 9 of 9 short sessions with it
# were fine (7 Dec). Until then, 13 of 22 shutdowns more than 10 minutes after boot
# were cut short and none of 19 earlier ones, so use a WAIT_S of 2400.
# Each result says if the text console was on the display (fbcon_test.sh), or the
# state of all suspects if suspects_test.sh is in the home directory of the phone.
# With stop_test.sh installed, use a WAIT_S of 2700; its last log line is added.
# Stops after MAX_BAD failures (default 2), below 40% battery, or if the phone
# stays away.
set -euo pipefail
PHONE="${PHONE:-user@172.16.42.1}"
dir="${1:?usage: $0 LOG_DIR [ROUNDS] [WAIT_S] [fill|nofill]}"; rounds="${2:-10}"; wait_s="${3:-60}"; fill="${4:-fill}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
mkdir -p "$dir"
on_phone() { timeout "${T:-60}" ssh -o BatchMode=yes -o ConnectTimeout=5 "$PHONE" "$@"; }
say() { echo "$(date +%T) $*" | tee -a "$dir/results.txt"; }
boot_id() { T=10 on_phone 'tr -d - < /proc/sys/kernel/random/boot_id' 2>/dev/null; }

# Touch all available memory except 1.2 GB, then read files into the cache.
FILL='python3 -c "
import mmap
free = next(int(l.split()[1]) for l in open(\"/proc/meminfo\") if l.startswith(\"MemAvailable\")) * 1024
n = max(0, free - 1200 * 1024 * 1024) & ~4095
m = mmap.mmap(-1, n)
for o in range(0, n, 4096): m[o] = 1
print(\"touched\", n >> 20, \"MB\")
"; find /usr -xdev -type f -exec cat {} + > /dev/null 2>&1; sed -n "1,5p" /proc/meminfo | tr -s " \n" " "'
DESKTOP='export XDG_RUNTIME_DIR=/run/user/$(id -u); pgrep kwin_wayland > /dev/null && pgrep plasmashell > /dev/null'
RESTART='export XDG_RUNTIME_DIR=/run/user/$(id -u); sync; busctl --user call org.kde.Shutdown /Shutdown org.kde.Shutdown logoutAndReboot'

wait_desktop() { # prints the boot id; $1: boot id to ignore
    local id end=$((SECONDS + 300))
    while ((SECONDS < end)); do
        id="$(boot_id)" && [[ "$id" != "$1" ]] && T=10 on_phone "$DESKTOP" 2>/dev/null && { echo "$id"; return; }
        sleep 4
    done
    return 1
}

[[ "${DRY:-}" == 1 ]] && { on_phone "$DESKTOP" && echo "desktop up"; T=300 on_phone "$FILL"; exit; }
bad=0
id="$(wait_desktop none)" || { say "phone or desktop not reachable"; exit 1; }
say "start: $(on_phone uname -r), $rounds rounds, wait $wait_s s, $fill"
for ((i = 1; i <= rounds; i++)); do
    charge="$(on_phone 'cat /sys/class/power_supply/bq27411*/capacity 2>/dev/null || cat /sys/class/power_supply/*/capacity' | head -1)"
    ((charge >= 40)) || { say "stopped: battery at $charge%"; exit 1; }
    sleep "$wait_s"
    state="$(on_phone 'echo "$(uname -r) up $(cut -d. -f1 /proc/uptime) s, $(sh suspects_test.sh status 2>/dev/null || echo "console on display: $(cat /sys/class/vtconsole/vtcon1/bind)")$([ ! -f /var/lib/stop-test/log.txt ] || echo "; stop test: $(tail -n 1 /var/lib/stop-test/log.txt)")"' || echo "state unknown")"
    if [[ "$fill" == fill ]]; then
        T=300 on_phone "$FILL" | tee -a "$dir/fill.txt" || { say "round $i: lost the phone while filling memory"; }
    fi
    now="$(boot_id || true)"
    if [[ "$now" == "$id" ]]; then
        T=20 on_phone "$RESTART" > "$dir/request.txt" 2>&1 || say "round $i: restart request: $(tail -1 "$dir/request.txt")"
    else
        say "round $i: no restart requested, the phone was away or had restarted by itself"
    fi
    next="$(wait_desktop "$id")" || { say "round $i: the phone did not come back in 5 min"; exit 1; }
    on_phone "journalctl -b $id -n 1500 --no-pager -o short-precise" > "$dir/$id.log"
    verdict="$(bash "$HERE/poweroff_round.sh" verdict < "$dir/$id.log" | head -1)"
    say "round $i: $verdict; $state ($id)"
    [[ "$verdict" == REBOOT* ]] || bad=$((bad + 1))
    id="$next"
    ((bad < ${MAX_BAD:-2})) || { say "stopped after $bad failures"; break; }
done
say "done: $bad failed"
