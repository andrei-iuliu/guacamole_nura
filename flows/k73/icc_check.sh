#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# On the phone, as any user: have the interconnect providers dropped their boot
# votes (sync_state)? Until they have, every bus and the memory stay at the boot
# level, also during sleep, and the SoC never reaches its deep sleep states.
#   sh icc_check.sh
# A provider without a state_synced file has no sync_state at all (sm8150 before
# patch 0095). A provider that reads 0 is still waiting for a consumer: the
# consumers listed below it have no bound driver (a node to disable, or a driver
# to build). Exit status: 0 if every provider has synced, 1 otherwise.
set -u
bad=0
for dev in /sys/bus/platform/devices/*.interconnect; do
    [ -e "$dev" ] || continue
    name=${dev##*/}
    if [ -r "$dev/state_synced" ]; then
        synced=$(cat "$dev/state_synced")
    else
        synced="none (no sync_state)"
    fi
    echo "$name: synced $synced"
    [ "$synced" = 1 ] && continue
    bad=1
    for link in /sys/class/devlink/platform:"$name"--*; do
        [ -e "$link" ] || continue
        status=$(cat "$link/status")
        [ "$status" = active ] || echo "  waiting for ${link##*--} ($status)"
    done
done
exit $bad
