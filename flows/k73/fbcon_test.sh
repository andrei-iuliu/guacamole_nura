#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# On the phone, as root: take the text console off the display in every other
# boot, to see if it causes the resets at shutdown. See restart_rounds.sh.
#   fbcon_test.sh install | remove
set -eu
unit=/etc/systemd/system/fbcon-test.service
count=/var/lib/fbcon-test.count
bind=/sys/class/vtconsole/vtcon1/bind
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
case "${1:-}" in
install)
    grep -q 'frame buffer' /sys/class/vtconsole/vtcon1/name || { echo "vtcon1 is not the display console" >&2; exit 1; }
    echo 0 > "$count"
    cat > "$unit" <<EOF
[Unit]
Description=Test: no text console on the display in every other boot
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'n=\$\$((\$\$(cat $count) + 1)); echo \$\$n > $count; [ \$\$((n %% 2)) = 0 ] || echo 0 > $bind'
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable fbcon-test.service
    sync
    echo "installed; it acts from the next boot" ;;
remove)
    systemctl disable fbcon-test.service || true
    rm -f "$unit" "$count"
    systemctl daemon-reload
    echo 1 > "$bind"
    sync
    echo "removed" ;;
*) echo "usage: $0 install|remove" >&2; exit 2 ;;
esac
