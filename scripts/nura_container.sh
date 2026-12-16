#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Run a rootless ./nura step in the build container, with all large files on one
# ext4 disk image.
#
#   scripts/nura_container.sh disk                create and mount the disk (sudo)
#   scripts/nura_container.sh umount              unmount it (sudo)
#   scripts/nura_container.sh image [NAME]        (re)build the container images
#                                                 (NAME: ubuntu or alpine; default both)
#   scripts/nura_container.sh run CMD [ARG...]    run any command in the container
#   scripts/nura_container.sh NURA_STEP [ARG...]  run ./nura NURA_STEP, e.g. kernel
#   scripts/nura_container.sh camera-lib [--recipe DIR]
#                                                 cross-build the libcamera-rear apk in
#                                                 the Alpine edge image (DIR outside the
#                                                 checkout is mounted read-only)
#
# The disk is <main checkout>/.work/build-disk.img (sparse), also when this is a
# linked worktree. It holds the images and every ignored build directory, which
# are mounted at their usual paths inside the container. Podman cannot store
# images on a virtiofs share, hence ext4. `./nura build` and `install` need real
# root or the phone and are refused here. The kernel steps use the Ubuntu image
# (container/Containerfile); camera-lib uses the Alpine one (Containerfile.alpine).
#
#   NURA_BUILD_DISK   disk image path    NURA_BUILD_DISK_SIZE  default 80G
#   JOBS              kernel make jobs, default nproc
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
GIT_COMMON="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)"
DISK="${NURA_BUILD_DISK:-$(dirname "$GIT_COMMON")/.work/build-disk.img}"
MNT="${DISK%/*}/disk"
IMAGE=localhost/nura-builder
ALPINE_IMAGE=localhost/nura-builder-alpine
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

build_image() {   # [ubuntu|alpine], default both
    case "${1:-all}" in
        ubuntu|all) pod build -t "$IMAGE" -f "$REPO/container/Containerfile" "$REPO/container" ;;&
        alpine|all) pod build -t "$ALPINE_IMAGE" -f "$REPO/container/Containerfile.alpine" "$REPO/container" ;;
        ubuntu) ;;
        *) die "unknown image: $1 (ubuntu or alpine)" ;;
    esac
}

run() {   # [--image NAME] [--ro DIR]... CMD [ARG...]
    mountpoint -q "$MNT" || die "build disk not mounted; run: scripts/nura_container.sh disk"
    local image=$IMAGE kind=ubuntu ro=()
    while [[ "${1:-}" == --image || "${1:-}" == --ro ]]; do
        if [[ "$1" == --image ]]; then kind=$2; [[ $2 == alpine ]] && image=$ALPINE_IMAGE; else ro+=("$2"); fi
        shift 2
    done
    pod image exists "$image" || build_image "$kind"
    local args=(--rm --userns=keep-id --security-opt label=disable -v "$REPO:$REPO" -w "$REPO"
                -e HOME=/tmp -e PYTHONDONTWRITEBYTECODE=1 -e "JOBS=${JOBS:-$(nproc)}"
                -e "NURA_DISK_TREE=$MNT/tree") d v
    [[ "$GIT_COMMON" == "$REPO"/* ]] || args+=(-v "$GIT_COMMON:$GIT_COMMON:ro")
    for d in "${DIRS[@]}"; do
        mkdir -p "$MNT/tree/$d" "$REPO/$d"
        args+=(-v "$MNT/tree/$d:$REPO/$d")
    done
    for v in NURA_UI NURA_KERNEL_OPTIONAL RC4_KERNEL_ROOT K73_KERNEL_ROOT NURA_KERNEL_BUILD \
             NURA_KERNEL_SOURCE_STATE NURA_KERNEL_DIR; do
        [[ -z "${!v:-}" ]] || args+=(-e "$v=${!v}")
    done
    local seen=" $REPO $GIT_COMMON "
    for d in "${ro[@]+"${ro[@]}"}"; do
        [[ "$d" == "$REPO"/* || "$seen" == *" $d "* ]] && continue
        seen+="$d "
        args+=(-v "$d:$d:ro")
    done
    [[ -t 0 && -t 1 ]] && args+=(-it)
    pod run "${args[@]}" "$image" "$@"
}

# camera-lib: mount a --recipe directory from outside the checkout read-only.
# When it is in a git checkout, the whole checkout and its git directory are
# mounted (read-only), so git sees a worktree owned by the user and the apk
# records the recipe's commit.
camera_lib() {
    local a prev="" ro=() d top common
    for a in "$@"; do
        d=""
        [[ "$prev" == --recipe ]] && d=$a
        [[ "$a" == --recipe=* ]] && d=${a#*=}
        if [[ -n "$d" ]]; then
            d="$(cd "$d" && pwd -P)" || die "no recipe directory: $d"
            if top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)"; then
                common="$(git -C "$d" rev-parse --path-format=absolute --git-common-dir)"
                ro+=(--ro "$top" --ro "$common")
            else
                ro+=(--ro "$d")
            fi
        fi
        prev=$a
    done
    run --image alpine "${ro[@]+"${ro[@]}"}" ./nura camera-lib "$@"
}

case "${1:-}" in
    disk) mount_disk; df -h "$MNT" ;;
    umount) sudo umount "$MNT" ;;
    image) mountpoint -q "$MNT" || die "run: scripts/nura_container.sh disk"; build_image "${2:-all}" ;;
    run) shift; (($#)) || die "run needs a command"; run "$@" ;;
    prereqs|fetch|firmware|baseline|kernel|kernel73|check|env) run ./nura "$@" ;;
    camera-lib) shift; camera_lib "$@" ;;
    build|install|shutdown|clean|debug-image|preflight|signing-key)
        die "./nura $1 is not supported in the rootless container" ;;
    *) sed -n '2,25p' "$0"; exit 2 ;;
esac
