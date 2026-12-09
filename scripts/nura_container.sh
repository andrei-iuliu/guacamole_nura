#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Run a rootless ./nura step in the build container, with all large files on one
# ext4 disk image.
#
#   scripts/nura_container.sh disk                create and mount the disk (sudo)
#   scripts/nura_container.sh umount              unmount it (sudo)
#   scripts/nura_container.sh image               (re)build the container image
#   scripts/nura_container.sh run CMD [ARG...]    run any command in the container
#   scripts/nura_container.sh NURA_STEP [ARG...]  run ./nura NURA_STEP, e.g. kernel
#
# The disk is <main checkout>/.work/build-disk.img (sparse), also when this is a
# linked worktree. It holds the images and every ignored build directory, which
# are mounted at their usual paths inside the container. Podman cannot store
# images on a virtiofs share, hence ext4. `./nura build` and `install` need real
# root or the phone and are refused here.
#
#   NURA_BUILD_DISK   disk image path    NURA_BUILD_DISK_SIZE  default 80G
#   JOBS              kernel make jobs, default nproc
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
GIT_COMMON="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)"
DISK="${NURA_BUILD_DISK:-$(dirname "$GIT_COMMON")/.work/build-disk.img}"
MNT="${DISK%/*}/disk"
IMAGE=localhost/nura-builder
# Ignored directories of the checkout that live on the disk.
DIRS=(.work local platform-tools ref build flows/rc4/build-source
      flows/rc4/local-storage/.work flows/rc4/local-storage/build)

die() { echo "ERROR: $*" >&2; exit 1; }
pod() { podman --root "$MNT/podman" --runroot "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/nura-podman" "$@"; }

mount_disk() {
    mountpoint -q "$MNT" && return 0
    if [[ ! -e "$DISK" ]]; then
        mkdir -p "${DISK%/*}"
        truncate -s "${NURA_BUILD_DISK_SIZE:-80G}" "$DISK"
        mkfs.ext4 -q -m 0 -L nura-build "$DISK"
    fi
    mkdir -p "$MNT"
    sudo mount -o loop,noatime "$DISK" "$MNT"
    sudo chown "$(id -u):$(id -g)" "$MNT"
}

build_image() { pod build -t "$IMAGE" -f "$REPO/container/Containerfile" "$REPO/container"; }

run() {
    mountpoint -q "$MNT" || die "build disk not mounted; run: scripts/nura_container.sh disk"
    pod image exists "$IMAGE" || build_image
    local args=(--rm --userns=keep-id --security-opt label=disable -v "$REPO:$REPO" -w "$REPO"
                -e HOME=/tmp -e PYTHONDONTWRITEBYTECODE=1 -e "JOBS=${JOBS:-$(nproc)}") d v
    [[ "$GIT_COMMON" == "$REPO"/* ]] || args+=(-v "$GIT_COMMON:$GIT_COMMON:ro")
    for d in "${DIRS[@]}"; do
        mkdir -p "$MNT/tree/$d" "$REPO/$d"
        args+=(-v "$MNT/tree/$d:$REPO/$d")
    done
    for v in NURA_UI NURA_KERNEL_OPTIONAL RC4_KERNEL_ROOT K73_KERNEL_ROOT NURA_KERNEL_BUILD \
             NURA_KERNEL_SOURCE_STATE NURA_KERNEL_DIR; do
        [[ -z "${!v:-}" ]] || args+=(-e "$v=${!v}")
    done
    [[ -t 0 && -t 1 ]] && args+=(-it)
    pod run "${args[@]}" "$IMAGE" "$@"
}

case "${1:-}" in
    disk) mount_disk; df -h "$MNT" ;;
    umount) sudo umount "$MNT" ;;
    image) mountpoint -q "$MNT" || die "run: scripts/nura_container.sh disk"; build_image ;;
    run) shift; (($#)) || die "run needs a command"; run "$@" ;;
    prereqs|fetch|firmware|baseline|kernel|kernel73|check|env) run ./nura "$@" ;;
    build|install|shutdown|clean|debug-image|preflight|signing-key)
        die "./nura $1 is not supported in the rootless container" ;;
    *) sed -n '2,18p' "$0"; exit 2 ;;
esac
