#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# On the phone, as root: 40 minutes after each boot, stop the services that end
# just before the resets at shutdown, one by one and without shutting down. If
# the phone resets, the last line of the log names the service.
#   stop_test.sh install | remove | status
# Three failures on 7.0 ended 0.09 to 0.15 s after hexagonrpcd-sdsp had stopped,
# while tuned was stopping (7 Dec). The services stay off until the next boot:
# hexagonrpcd must not be started twice, so it is masked until then.
set -eu
unit=/etc/systemd/system/stop-test.service
self=/usr/local/libexec/stop-test
dir=/var/lib/stop-test
log=$dir/log.txt
say() { echo "$(date +%T) up $(cut -d. -f1 /proc/uptime) s: $*" >> "$log"; sync; }
case "${1:-}" in
install)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    mkdir -p "$dir" "${self%/*}"
    install -m 755 "$0" "$self"
    cat > "$unit" <<EOF
[Unit]
Description=Test: stop services one by one 40 minutes after boot
After=systemd-pstore.service
[Service]
ExecStart=$self run
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable stop-test.service
    sync
    echo "installed; it acts from the next boot" ;;
run)
    id=$(tr -d - < /proc/sys/kernel/random/boot_id)
    say "boot $id"
    # The kernel log of a boot that ended in a reset, readable without root.
    for f in /var/lib/systemd/pstore/console-ramoops-0; do
        [ ! -f "$f" ] || install -m 644 "$f" "$dir/console-before-$id.txt"
    done
    up=$(cut -d. -f1 /proc/uptime)
    [ "$up" -ge 2400 ] || sleep $((2400 - up))
    for s in iio-sensor-proxy hexagonrpcd-sdsp tuned-ppd tuned ModemManager; do
        say "stopping $s"
        systemctl mask --runtime "$s.service" > /dev/null 2>&1 || true
        systemctl stop "$s.service" || true
        say "stopped $s: $(systemctl is-active "$s.service" || true)"
        sleep 40
    done
    say "survived all" ;;
remove)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    systemctl disable --now stop-test.service || true
    rm -f "$unit" "$self"
    systemctl daemon-reload
    sync
    echo "removed; restart the phone. The log stays in $dir" ;;
status) tail -n 1 "$log" ;;
*) echo "usage: $0 install|remove|status" >&2; exit 2 ;;
esac
