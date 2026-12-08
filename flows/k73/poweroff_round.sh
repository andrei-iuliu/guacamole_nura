#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# One round of the power-off test, on the host. The phone is in fastboot.
#
#   flows/k73/poweroff_round.sh BOOT_IMG LOG_DIR [NOTE]
#       boot the image from RAM, grade the power-off before it and remember this
#       boot for the next round. NOTE: what was seen, e.g. "unplugged, stayed off"
#   flows/k73/poweroff_round.sh verdict < JOURNAL  grade the end of one boot
#
# Between rounds, turn the phone off from its power menu. CLEAN covers userspace
# only: a hang after "Journal stopped" has to be seen by eye. A kernel console
# saved by the next boot means a warm reset, since a real power-off clears the RAM.
# Test with and without a charger: the 6 Dec failure came 21 s after plugging one
# in. A charger can also start a phone that is off, without any kernel console.
set -euo pipefail
PHONE="${PHONE:-user@172.16.42.1}"
RELEASE=7.3.8-sm8150-guacamole-rc5
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"

verdict() {
    awk '/System is powering down|poweroff requested/ {req=1}
         /System is rebooting|reboot requested/ {rreq=1}
         /Reached target System Power Off/ {off=1}
         /Reached target System Reboot/ {reboot=1}
         /systemd-journald.*Journal stopped/ {stopped=1}
         NF {last=$0}
         END {
             if (off && stopped) print "CLEAN power-off"
             else if (reboot && stopped) print "REBOOT, not a power-off"
             else if (req || off) print "CUT SHORT during power-off"
             else if (rreq || reboot) print "CUT SHORT during restart"
             else print "ENDED with no power-off in this log"
             print "  last line: " substr(last, 1, 150)
         }'
}
if [[ "${1:-}" == verdict ]]; then verdict; exit; fi

img="$(realpath -e -- "${1:?usage: $0 BOOT_IMG LOG_DIR}")"
dir="${2:?usage: $0 BOOT_IMG LOG_DIR}"
mkdir -p "$dir"
on_phone() { timeout 60 ssh -o BatchMode=yes -o ConnectTimeout=5 "$PHONE" "$@"; }

bash "$REPO/scripts/fastboot_boot.sh" "$img"
for ((i = 0; i < 40; i++)); do
    release="$(on_phone uname -r 2>/dev/null)" && break
    sleep 4
done
[[ "${release:-}" == "$RELEASE" ]] ||
    { echo "ERROR: expected $RELEASE, the phone runs '${release:-nothing reachable}'" >&2; exit 1; }
boot="$(on_phone 'tr -d - < /proc/sys/kernel/random/boot_id')"
echo "booted $release, boot $boot"
on_phone 'systemctl show | grep -i watchdog; journalctl -b --no-pager | grep -i watchdog | grep -v PM:' 2>&1 |
    tee "$dir/$boot.watchdog" || true

if [[ -s "$dir/armed" ]]; then
    prev="$(cat "$dir/armed")"
    [[ "$prev" != "$boot" ]] || { echo "ERROR: the phone did not restart" >&2; exit 1; }
    on_phone "journalctl -b $prev -n 1500 --no-pager -o short-precise" > "$dir/$prev.log"
    result="$(verdict < "$dir/$prev.log")"
    # Boots in between: the phone came back by itself, or 7.0 was started by hand.
    later="$(on_phone 'journalctl --list-boots --no-pager' |
        awk -v a="$prev" '$2 ~ /^[0-9a-f]+$/ && on {print $2} $2 == a {on=1}')"
    # Only the first boot after the power-off can have saved its console.
    warm=no
    saved="$(on_phone "journalctl -b ${later%%$'\n'*} -t systemd-pstore --no-pager" || true)"
    [[ "$saved" != *console-ramoops* ]] || warm=yes
    printf '%s  %s\n  boots in between: %s\n  warm reset: %s\n  seen: %s\n' "$(date '+%F %T')" "$result" \
        "$(($(wc -w <<< "$later") - 1))" "$warm" "${3:-no note}" | tee -a "$dir/results.txt"
    [[ "$warm" == no ]] || on_phone 'tar -C /var/lib/systemd -cf - pstore' > "$dir/$prev.pstore.tar" ||
        echo "  could not read the saved console; copy /var/lib/systemd/pstore with sudo"
fi
echo "$boot" > "$dir/armed"
echo "ready: use the phone for a minute, unplug it or plug in the charger, then turn it off from the power menu"
