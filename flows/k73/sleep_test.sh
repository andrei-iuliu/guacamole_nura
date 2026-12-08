#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Run on the phone as root. It runs as its own unit, because SSH over USB can
# drop. Log: /var/log/k73-sleep.log; "DONE" is the last line of a good run.
#   sudo sh sleep_test.sh rehearse [ROUNDS]   pm_test levels freezer, devices and
#                                             platform: 5 s each, never really asleep
#   sudo sh sleep_test.sh real [ROUNDS]       s2idle for 20 s, woken by the RTC,
#                                             40 s awake between rounds
# If the phone hangs, the last "START" line names the step. Restart it with
# Power + Volume Up; the kernel log of the hang is then in pstore.
LOG=/var/log/k73-sleep.log
if [ "$1" != --run ]; then
	[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
	install -m755 "$0" /run/k73-sleep.sh
	exec systemd-run --quiet --collect --unit=k73-sleep sh /run/k73-sleep.sh --run "${1:?rehearse or real}" "${2:-2}"
fi
note() { echo "$(date +%T) $*" >> $LOG; echo "k73-sleep: $*" > /dev/kmsg; sync; }
powersave=$(systemctl is-active op7-screen-off-powersave 2>/dev/null)
restore() {
	echo none > /sys/power/pm_test
	echo 0 > /sys/power/pm_print_times
	echo 0 > /sys/power/pm_debug_messages
	echo Y > /sys/module/printk/parameters/console_suspend
	[ "$powersave" != active ] || systemctl start op7-screen-off-powersave
}
trap restore EXIT
: > $LOG
chmod 644 $LOG
[ "$powersave" != active ] || systemctl stop op7-screen-off-powersave
echo 1 > /sys/power/pm_print_times
echo 1 > /sys/power/pm_debug_messages
echo N > /sys/module/printk/parameters/console_suspend	# keep ramoops logging
note "kernel $(uname -r), $2, rounds $3"
modem() {
	for p in /sys/class/remoteproc/*; do
		[ "$(cat "$p/state")" = running ] || note "PROBLEM $(cat "$p/name") $(cat "$p/state")"
	done
}
case "$2" in
rehearse) levels="freezer devices platform"; awake=8 ;;
real) levels=none; awake=40 ;;
*) note "unknown mode $2"; exit 2 ;;
esac
rtc=/sys/class/rtc/rtc0
for level in $levels; do
	i=1
	while [ $i -le "$3" ]; do
		note "START $level $i"
		echo $level > /sys/power/pm_test
		if [ $level = none ]; then
			echo 0 > $rtc/wakealarm
			echo +20 > $rtc/wakealarm
		fi
		t0=$(cat $rtc/since_epoch)
		if echo freeze > /sys/power/state 2>> $LOG; then r=ok; else r=FAILED; fi
		t1=$(cat $rtc/since_epoch)
		note "END $level $i $r, $((t1 - t0)) s, wake irq $(cat /sys/power/pm_wakeup_irq 2>/dev/null)"
		sleep $awake
		modem
		[ $r = ok ] || { note "STOPPED"; exit 1; }
		i=$((i + 1))
	done
done
for f in /sys/kernel/debug/qcom_stats/*; do
	[ -f "$f" ] && echo "$(basename "$f"): $(grep -E 'Count|Accumulated' "$f" | tr -s ' \n' ' ')" >> $LOG
done
note "DONE"
