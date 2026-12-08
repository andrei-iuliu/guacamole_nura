#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Build the 7.3 kernel, rootless. See README.md.
#   ./nura kernel73 [--optional venus]     K73_KERNEL_ROOT: default .work/k73
set -euo pipefail
K73="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO="$(cd "$K73/../.." && pwd -P)"
OUT="${K73_KERNEL_ROOT:-$REPO/.work/k73}"
optional=""
while (($#)); do
    case "$1" in
        --optional) optional+=" ${2:?--optional needs a set name}"; shift 2 ;;
        *) echo "usage: $0 [--optional NAME]" >&2; exit 2 ;;
    esac
done
NURA_RECIPE_DIR="$K73/linux-postmarketos-qcom-sm8150" \
NURA_KERNEL_RELEASE=7.3.8-sm8150-guacamole-rc5 \
NURA_KERNEL_OPTIONAL="$optional" NURA_KERNEL_OPTIONAL_DIR="$K73/optional" \
NURA_KERNEL_STATE="$OUT/kernel-state" NURA_KERNEL_OUTPUT="$OUT/kernel-state/output" \
NURA_KERNEL_STAGE="$OUT/kernel-output/kernel-package" NURA_KERNEL_IMAGE="$OUT/kernel-output/Image" \
    exec bash "$REPO/scripts/build_rear_camera_kernel.sh"
