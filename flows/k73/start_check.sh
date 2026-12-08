#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Runs in the initramfs of the test image, twice (test_image.sh puts it there):
#   start_check.sh early | late
# On 8 Dec 2026 one start ran about 100 times too slowly and its beginning was not logged.
# This times a small loop (processor) and a memory fill, and writes one "k73-start" line to
# the kernel log, about 0.2 s in all. The early run also copies the kernel log to pmsg, which
# survives a warm reset. After a slow start the state of the clocks, buses and power domains and
# the kernel log are saved on the phone in /var/log/nura-start/.
stage="$1"
root="${NURA_ROOT:-/sysroot}"
kmsg="${NURA_KMSG:-/dev/kmsg}"
pmsg="${NURA_PMSG:-/dev/pmsg0}"
state="${NURA_STATE:-/run/nura-start.txt}"

# Uptime in 1/100 s; the leading 1 keeps the shell from reading 08 as octal.
now() {
	read -r up _ < /proc/uptime
	echo $((${up%.*} * 100 + 1${up#*.} - 100))
}

t0=$(now)
i=0
while [ $i -lt 20000 ]; do i=$((i + 1)); done
t1=$(now)
dd if=/dev/zero of=/dev/null bs=4M count=64 2>/dev/null
t2=$(now)
cpu=$(((t1 - t0) * 10))
mem=$(((t2 - t1) * 10))
freq=""
for p in /sys/devices/system/cpu/cpufreq/policy*; do
	[ -r "$p/scaling_cur_freq" ] && freq="$freq $(cat "$p/scaling_cur_freq")/$(cat "$p/scaling_max_freq")"
done
word=normal
# Limits: several times the normal values, and a start that is late by a minute.
if [ $cpu -gt "${NURA_CPU_MS:-1000}" ] || [ $mem -gt "${NURA_MEM_MS:-1000}" ] || [ "$t0" -gt 9000 ]; then
	word=SLOW
fi
line="k73-start: $stage $word, up $((t0 / 100)) s, loop $cpu ms, memory $mem ms, kHz$freq"
echo "$line" > "$kmsg"

[ "$stage" = early ] && [ -c "$pmsg" ] && dmesg > "$pmsg"

if [ $word = SLOW ]; then
	dbg=/tmp/nura-dbg
	mkdir -p $dbg
	mount -t debugfs debugfs $dbg 2>/dev/null
	{
		echo "$line"
		for f in interconnect/interconnect_summary pm_genpd/pm_genpd_summary clk/clk_summary; do
			echo "== $f"
			cat "$dbg/$f" 2>&1
		done
	} >> "$state"
	umount $dbg 2>/dev/null
	[ -c "$pmsg" ] && cat "$state" > "$pmsg"
fi

if [ "$stage" = late ] && [ -e "$state" ]; then
	dir="$root/var/log/nura-start"
	read -r boot < /proc/sys/kernel/random/boot_id
	mkdir -p "$dir" && { cat "$state"; echo "== dmesg"; dmesg; } > "$dir/${boot%%-*}.txt" && sync
fi
exit 0
