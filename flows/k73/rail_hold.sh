#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# On the phone, as root: hold the modem's power rail (mss.lvl) again before the
# modem is stopped at shutdown.
#   rail_hold.sh install | remove | status
# guacamole-mss-release drops the vote of the application processor on that rail
# after every boot, so nothing but the modem holds it, and rmtfs stops the modem at
# shutdown. In a reset on 7 Dec the recording ends 0.1 s after the modem had stopped.
# That the missing vote causes the reset is not proven; this tests it.
# The service stops before rmtfs (it starts after it), so its ExecStop comes first.
# The kernel logs "mss_vote: mss.lvl (...) active corner 9: 0" when it worked.
set -eu
unit=guacamole-mss-release.service
dir=/etc/systemd/system/$unit.d
conf=$dir/nura-rail-hold.conf
case "${1:-}" in
install)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    mkdir -p "$dir"
    cat > "$conf" <<'CONF'
# Written by rail_hold.sh
[Service]
ExecStop=/bin/sh -c 'echo 9 > /sys/module/guacamole_mss_vote/parameters/level'
CONF
    chmod 644 "$conf"
    systemctl daemon-reload
    sync
    echo "installed; it acts at the next shutdown" ;;
remove)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    rm -f "$conf"
    rmdir "$dir" 2> /dev/null || true
    systemctl daemon-reload
    sync
    echo "removed" ;;
status)
    echo "rail service: $(systemctl is-active "$unit" || true)," \
        "$(systemctl show -p ExecStop "$unit" | grep -q parameters/level && echo "held at shutdown" || echo "not held at shutdown")" ;;
*) echo "usage: $0 install|remove|status" >&2; exit 2 ;;
esac
