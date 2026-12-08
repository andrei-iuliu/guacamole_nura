#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# On the phone, as root: take several suspects for the resets at shutdown out of
# every boot at once. If a reset still happens, none of them is the only cause.
#   suspects_test.sh install | remove | status
# - the GPU never powers down (udev rule)
# - the shutdown splash does not start (masked)
# - the speaker amplifier driver does not load, so no sound card (blacklist)
# - no text console on the display (service)
# Everything acts from the next boot. The sensor services stay on: without
# hexagonrpcd the sensor DSP crashes and restarts every 40 s (7 Dec, 2 rounds).
set -eu
rule=/etc/udev/rules.d/99-suspects-test.rules
black=/etc/modprobe.d/suspects-test.conf
unit=/etc/systemd/system/suspects-test.service
splash="plymouth-reboot.service plymouth-poweroff.service"
sensors="hexagonrpcd-sdsp.service iio-sensor-proxy.service" # masked by the first version
status() {
    echo "GPU power: $(cat /sys/bus/platform/devices/2c00000.gpu/power/control)," \
        "splash: $(systemctl is-enabled plymouth-reboot.service || true)," \
        "sensor service: $(systemctl is-active hexagonrpcd-sdsp.service || true)," \
        "amplifiers: $(ls -d /sys/bus/i2c/drivers/tfa9874/1-* 2>/dev/null | wc -l)," \
        "console on display: $(cat /sys/class/vtconsole/vtcon1/bind)"
}
case "${1:-}" in
install)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    grep -q 'frame buffer' /sys/class/vtconsole/vtcon1/name || { echo "vtcon1 is not the display console" >&2; exit 1; }
    for s in $splash; do
        [ ! -e "/etc/systemd/system/$s" ] || [ -L "/etc/systemd/system/$s" ] ||
            { echo "/etc/systemd/system/$s exists; not touched" >&2; exit 1; }
    done
    # The earlier console test (fbcon_test.sh) would undo this in every other boot.
    systemctl disable fbcon-test.service 2>/dev/null || true
    rm -f /etc/systemd/system/fbcon-test.service /var/lib/fbcon-test.count
    echo 'ACTION=="add", SUBSYSTEM=="platform", KERNEL=="2c00000.gpu", ATTR{power/control}="on"' > "$rule"
    mkdir -p "${black%/*}"
    echo 'blacklist snd_soc_tfa9874' > "$black"
    cat > "$unit" <<EOF
[Unit]
Description=Test: no text console on the display
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'echo 0 > /sys/class/vtconsole/vtcon1/bind'
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl unmask $sensors
    systemctl mask $splash
    systemctl enable suspects-test.service
    sync
    echo "installed; it acts from the next boot" ;;
remove)
    [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
    systemctl disable suspects-test.service || true
    rm -f "$rule" "$black" "$unit"
    systemctl unmask $sensors $splash
    systemctl daemon-reload
    sync
    echo "removed; restart the phone to get the sound back" ;;
status) status ;;
*) echo "usage: $0 install|remove|status" >&2; exit 2 ;;
esac
