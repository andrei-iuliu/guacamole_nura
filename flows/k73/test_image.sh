#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Pack a RAM-only test image of the 7.3 kernel. It does not talk to the phone.
#
#   flows/k73/test_image.sh PHONE_INITRAMFS
#
# PHONE_INITRAMFS is /boot/initramfs from the phone. Its 7.0 modules are replaced
# with the same 7.3 ones. The full 7.3 set is in /k73, and a hook mounts it in
# memory over /usr/lib/modules of the installed system. So nothing needs to be installed on the phone. Booted
# from RAM, a reboot returns to what boot_b holds. Needs cpio, kmod and zstd
# (they are in the build container). Output: $K73_KERNEL_ROOT/test-image/boot.img
set -euo pipefail
K73="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO="$(cd "$K73/../.." && pwd -P)"
OUT="${K73_KERNEL_ROOT:-$REPO/.work/k73}"
RELEASE=7.3.8-sm8150-guacamole-rc5
PKG="$OUT/kernel-output/kernel-package"
IMG="$OUT/test-image"
base="$(realpath -e -- "${1:?usage: $0 PHONE_INITRAMFS}")"
[[ "$(cat "$PKG/usr/share/kernel/postmarketos-qcom-sm8150/kernel.release")" == "$RELEASE" ]] ||
    { echo "ERROR: no $RELEASE build in $PKG" >&2; exit 1; }

rm -rf -- "$IMG"
mkdir -p "$IMG/root"
(cd "$IMG/root" && zstd -dcq -- "$base" | cpio -idm --quiet --no-absolute-filenames)
# Only the modules that the phone's initramfs has may load early. With the full
# set there, udev probes drivers before the rootfs with their firmware is mounted.
mapfile -t early < <(find "$IMG/root/usr/lib/modules" -name '*.ko*' -printf '%f\n' | sed 's/\.ko.*//' | sort)
((${#early[@]})) || { echo "ERROR: no modules in $base" >&2; exit 1; }
rm -rf -- "$IMG/root/usr/lib/modules"
full="$IMG/root/k73/$RELEASE"
small="$IMG/root/usr/lib/modules/$RELEASE"
mkdir -p "$IMG/root/k73" "$small"
cp -a "$PKG/usr/lib/modules/$RELEASE" "$full"
cp "$full"/modules.{order,builtin,builtin.modinfo} "$small/"
for name in "${early[@]}"; do
    # The module and its dependencies, from modules.dep; built in: nothing to do.
    line="$(grep -E "(^|/)${name//[-_]/[-_]}\.ko[^:/]*:" "$full/modules.dep" || true)"
    for file in ${line/:/ }; do install -Dm644 "$full/$file" "$small/$file"; done
done
depmod -b "$IMG/root/usr" "$RELEASE"
echo "early modules: $(find "$small" -name '*.ko*' -printf '%f ')"
cat > "$IMG/root/hooks-cleanup/50-k73-modules.sh" <<EOF
#!/bin/sh
# In memory only: hide the installed module trees behind the 7.3 one.
mount -t tmpfs -o mode=755,size=128m k73-modules /sysroot/usr/lib/modules &&
	cp -a /k73/$RELEASE /sysroot/usr/lib/modules/ &&
	echo "k73: modules mounted in memory" > /dev/kmsg ||
	echo "k73: ERROR: could not mount the modules" > /dev/kmsg
EOF
chmod 755 "$IMG/root/hooks-cleanup/50-k73-modules.sh"
# Times the start and saves the log of a slow one; see start_check.sh.
install -m755 "$K73/start_check.sh" "$IMG/root/k73/start_check.sh"
echo 'sh /k73/start_check.sh early' > "$IMG/root/hooks/00-start-check.sh"
echo 'sh /k73/start_check.sh late' > "$IMG/root/hooks-cleanup/90-start-check.sh"
(cd "$IMG/root" && find . -mindepth 1 -print0 | LC_ALL=C sort -z |
    cpio -0 -o -H newc -R 0:0 --quiet) | zstd -q -19 -T0 -o "$IMG/initramfs"
rm -rf -- "$IMG/root"

# The default log buffer (128 KiB) lost the beginning of the slow start of 8 Dec 2026.
# K73_EXTRA_CMDLINE adds test parameters, e.g. modprobe.blacklist=qcom_camss.
EXTRA_CMDLINE="log_buf_len=4M${K73_EXTRA_CMDLINE:+ $K73_EXTRA_CMDLINE}" \
RELEASE="$RELEASE" KERNEL_DIR="$PKG" INITRAMFS="$IMG/initramfs" OUTPUT_DIR="$IMG" \
KERNEL_SOURCE="$OUT/kernel-state/linux-7.3.8" \
    bash "$REPO/flows/rc4/local-storage/scripts/build_local_bootimg.sh"
