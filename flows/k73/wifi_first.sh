#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# On the phone, as root: take Wi-Fi down at shutdown and wait 3 s before the modem
# is stopped.
#   wifi_first.sh install | remove | status
# The WLAN firmware runs on the modem. NetworkManager, wpa_supplicant and rmtfs (which
# stops the modem) stop within about 40 ms of each other, so ath10k can still be
# disconnecting when the modem goes away. On 8 Dec one restart on 7.3 showed WMI
# timeouts in that window, and the recorded resets all fall into the modem stop or just
# after it. That the overlap causes them is not proven; this tests it.
# Units stop in the reverse of their start order: this one starts after rmtfs and
# before the two network services, so it stops between them.
# The kernel log shows "nura-wifi-first: wlan0 ..." and "nura-wifi-first: modem may stop".
set -eu
unit=nura-wifi-first.service
file=/etc/systemd/system/$unit
case "${1:-}" in
install)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    cat > "$file" <<'UNIT'
# Written by wifi_first.sh
[Unit]
Description=Test: take Wi-Fi down before the modem stops
After=rmtfs.service
Before=NetworkManager.service wpa_supplicant.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/true
ExecStop=-/bin/sh -c 'echo "nura-wifi-first: taking wlan0 down" > /dev/kmsg; ip link set wlan0 down; echo "nura-wifi-first: wlan0 down, result $$?, flags $$(cat /sys/class/net/wlan0/flags)" > /dev/kmsg; sleep 3; echo "nura-wifi-first: modem may stop" > /dev/kmsg'
TimeoutStopSec=30
[Install]
WantedBy=multi-user.target
UNIT
    chmod 644 "$file"
    systemctl daemon-reload
    systemctl enable --now "$unit"
    sync
    echo "installed; it acts at the next shutdown" ;;
remove)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    # Stopping the unit would take Wi-Fi down now, so only drop it from the next boot.
    systemctl disable "$unit" 2> /dev/null || true
    rm -f "$file"
    sync
    echo "removed; gone after the next restart, which still takes Wi-Fi down first" ;;
status)
    echo "Wi-Fi first: $(systemctl is-active "$unit" || true), $(systemctl is-enabled "$unit" 2> /dev/null || true)" ;;
*) echo "usage: $0 install|remove|status" >&2; exit 2 ;;
esac
