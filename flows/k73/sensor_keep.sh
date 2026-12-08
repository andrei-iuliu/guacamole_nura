#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# On the phone, as root: leave the file server of the sensor DSP (hexagonrpcd-sdsp)
# running until the kernel restarts or powers off, instead of stopping it first.
#   sensor_keep.sh install | remove | status
# It acts on shutdowns from the next boot on. In a reset on 7 Dec the last kernel
# messages were a watchdog crash of that DSP, 1.9 s after this service had stopped.
# That the stop causes the crash, and the crash the reset, is not proven.
set -eu
unit=hexagonrpcd-sdsp.service
dir=/etc/systemd/system/$unit.d
conf=$dir/nura-sensor-keep.conf
case "${1:-}" in
install)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    mkdir -p "$dir"
    # Without the default dependencies systemd does not stop the unit at shutdown;
    # the last line spares it from the final kill. After= keeps the start order.
    cat > "$conf" <<EOF
# Written by sensor_keep.sh
[Unit]
DefaultDependencies=no
After=sysinit.target basic.target
SurviveFinalKillSignal=yes
EOF
    chmod 644 "$conf"
    systemctl daemon-reload
    sync
    echo "installed; it acts from the next boot" ;;
remove)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    rm -f "$conf"
    rmdir "$dir" 2> /dev/null || true
    systemctl daemon-reload
    sync
    echo "removed; restart the phone" ;;
status)
    echo "sensor service: $(systemctl is-active "$unit" || true)," \
        "$(systemctl show -p DefaultDependencies,SurviveFinalKillSignal "$unit" | tr '\n' ' ')" ;;
*) echo "usage: $0 install|remove|status" >&2; exit 2 ;;
esac
