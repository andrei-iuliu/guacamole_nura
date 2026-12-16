#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Cross-build an aarch64 APKBUILD recipe (default: libcamera-rear) into an .apk
# without pmbootstrap or qemu. Runs inside the Alpine build container:
#
#   scripts/nura_container.sh camera-lib [--recipe DIR]   (from the host)
#   ./nura camera-lib [--recipe DIR]                      (inside the container)
#
# What it does, in abuild's order:
#   1. reads the APKBUILD by sourcing it (scripts/apkbuild_cross.py), so pkgver,
#      pkgrel, source, sha512sums and depends come from the recipe only;
#   2. fills an aarch64 Alpine edge sysroot with the recipe's -dev makedepends
#      plus the GCC runtime (apk --arch aarch64 --no-scripts, signatures checked
#      against alpine-keys), reused across runs;
#   3. downloads the remote sources, checks every source against sha512sums,
#      unpacks, and applies the patches in source= order (any reject fails);
#   4. runs the recipe's own prepare()/build()/package() with abuild's cross
#      environment: abuild-meson gets an extra cross file for clang/lld
#      targeting aarch64-alpine-linux-musl and abuild's CFLAGS/LDFLAGS;
#   5. writes .PKGINFO the way abuild does (depends, provides, so:/cmd:
#      provides and so: depends traced against the sysroot) and packs a v2 apk
#      with abuild-tar; it is not signed (install with --allow-untrusted);
#   6. installs that apk with its depends into a fresh aarch64 root from Alpine
#      edge and checks that every ELF's NEEDED libraries resolve there.
#
# State (sysroot, downloads, work dirs): .work/camera-lib/ on the build disk.
# Output: flows/rc4/local-storage/build/camera-lib/<pkgname>-<pkgver>-r<pkgrel>.apk
# (on the host: <build disk>/tree/flows/rc4/local-storage/build/camera-lib/),
# with its .PKGINFO and the NEEDED report next to it.
#
#   NURA_ALPINE_MIRROR   default https://dl-cdn.alpinelinux.org/alpine (edge is used)
#   JOBS                 build jobs, default nproc
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
RECIPE="$REPO/flows/local-storage/device/testing/rear-camera/libcamera-rear"
STATE="$REPO/.work/camera-lib"
OUT="$REPO/flows/rc4/local-storage/build/camera-lib"
MIRROR="${NURA_ALPINE_MIRROR:-https://dl-cdn.alpinelinux.org/alpine}"
TOOL="$REPO/scripts/apkbuild_cross.py"
export CARCH=aarch64 CHOST=aarch64-alpine-linux-musl CBUILD=x86_64-alpine-linux-musl
# Toolchain runtime the cross compiler takes from the sysroot.
SYSROOT_BASE=(musl-dev gcc g++ libstdc++-dev)

die() { echo "camera-lib: ERROR: $*" >&2; exit 1; }
msg() { echo "== $*"; }

while (($#)); do
    case "$1" in
        --recipe) RECIPE="${2:?--recipe needs a directory}"; shift ;;
        --recipe=*) RECIPE="${1#*=}" ;;
        -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
    shift
done
[[ "${NURA_CONTAINER:-}" == alpine ]] ||
    die "runs in the Alpine build container: scripts/nura_container.sh camera-lib [--recipe DIR]"
RECIPE="$(cd "$RECIPE" && pwd -P)" || die "no recipe directory: $RECIPE"
APKBUILD="$RECIPE/APKBUILD"

# --- 1. recipe ---------------------------------------------------------------
mkdir -p "$STATE" "$OUT"
info="$(python3 -I "$TOOL" info "$APKBUILD" --workdir "$STATE/work")" || die "cannot use $APKBUILD"
eval "$info"
PKG="$R_pkgname-$R_pkgver-r$R_pkgrel"
WORK="$STATE/work"
SYSROOT="$STATE/sysroot-$CARCH"
DIST="$STATE/distfiles"
msg "$PKG from $RECIPE"
has_option() { local o; for o in "${R_options[@]}"; do [[ "$o" == "$1" ]] && return 0; done; return 1; }
has_option '!strip' || die "options= lacks !strip; stripping is not implemented in the cross build"
has_option '!tracedeps' && die "options=!tracedeps is not implemented in the cross build"

build_deps=("${R_makedepends_build[@]:-${R_makedepends[@]}}")
host_src=("${R_makedepends_host[@]:-${R_makedepends[@]}}")
host_deps=()
for d in "${host_src[@]}"; do
    case "$d" in *-dev|*-headers|linux-headers) host_deps+=("$d") ;; esac
done
missing=()
for d in "${build_deps[@]}"; do
    case "$d" in *-dev|*-headers|linux-headers) continue ;; esac
    apk info -e "$d" >/dev/null 2>&1 || missing+=("$d")
done
((${#missing[@]} == 0)) ||
    die "build-side makedepends missing from the image: ${missing[*]} (add them to container/Containerfile.alpine)"

# --- 2. aarch64 sysroot --------------------------------------------------------
new_root() {   # dir: an empty aarch64 apk root with Alpine's keys and edge repositories
    rm -rf "$1"
    mkdir -p "$1/etc/apk/keys"
    cp /usr/share/apk/keys/"$CARCH"/*.pub "$1/etc/apk/keys/"
    printf '%s/edge/main\n%s/edge/community\n' "$MIRROR" "$MIRROR" > "$1/etc/apk/repositories"
}
apk_root() { local root=$1; shift; apk --root "$root" --arch "$CARCH" --no-interactive "$@"; }

if [[ -f "$SYSROOT/lib/apk/db/installed" ]]; then
    msg "sysroot: reusing $SYSROOT"
    apk_root "$SYSROOT" add --no-scripts -q "${SYSROOT_BASE[@]}" "${host_deps[@]}"
else
    msg "sysroot: creating $SYSROOT"
    new_root "$SYSROOT"
    apk_root "$SYSROOT" --initdb --usermode add --no-scripts -q "${SYSROOT_BASE[@]}" "${host_deps[@]}"
fi

# --- 3. sources ----------------------------------------------------------------
mkdir -p "$DIST"
for entry in "${R_source[@]}"; do
    case "${entry#*::}" in http://*|https://*|ftp://*) ;; *) continue ;; esac
    name="${entry%%::*}"; name="${name##*/}"
    [[ -f "$DIST/$name" ]] && continue
    msg "fetch $name"
    curl -fL --retry 3 -o "$DIST/$name.part" "${entry#*::}"
    mv "$DIST/$name.part" "$DIST/$name"
done
python3 -I "$TOOL" sources "$APKBUILD" "$DIST" || die "source check failed (delete a bad download in $DIST to fetch it again)"
msg "sources: ${#R_source_files[@]} files match sha512sums"

rm -rf "$WORK"
srcdir="$WORK/src" pkgdir="$WORK/pkg"
mkdir -p "$srcdir" "$pkgdir"
for entry in "${R_source[@]}"; do
    name="${entry%%::*}"; name="${name##*/}"
    case "${entry#*::}" in http://*|https://*|ftp://*) file="$DIST/$name" ;; *) file="$RECIPE/$name" ;; esac
    case "$name" in
        *.tar|*.tar.gz|*.tgz|*.tar.bz2|*.tar.xz|*.tar.zst) tar -C "$srcdir" -xf "$file" ;;
        *.zip) die "zip sources are not supported" ;;
    esac
    cp "$file" "$srcdir/$name"
done

# --- 4. prepare, build, package --------------------------------------------------
# Compiler flags exactly as abuild sets them (default.conf), passed through the
# cross file so they apply to the aarch64 compiler only.
CROSSFILE="$WORK/clang-$CARCH.cross"
(
    set +u
    # shellcheck source=/dev/null
    . /usr/share/abuild/default.conf
    q() { local a out=(); for a in $1; do out+=("'$a'"); done; local IFS=,; echo "[${out[*]}]"; }
    t="--target=$CHOST"
    cat > "$CROSSFILE" <<EOF
[binaries]
c = ['clang', '$t', '--sysroot=$SYSROOT']
cpp = ['clang++', '$t', '--sysroot=$SYSROOT']
ar = 'llvm-ar'
c_ld = 'lld'
cpp_ld = 'lld'
[built-in options]
c_args = $(q "$CFLAGS")
cpp_args = $(q "$CXXFLAGS")
c_link_args = $(q "$LDFLAGS")
cpp_link_args = $(q "$LDFLAGS")
[properties]
pkg_config_libdir = ['$SYSROOT/usr/lib/pkgconfig', '$SYSROOT/usr/share/pkgconfig']
EOF
)

msg "prepare, build and package (recipe functions: ${R_functions[*]})"
# The subshell must not be tested by || or if, or set -e stops working inside it.
set +e
(
    set -e
    export srcdir pkgdir startdir="$RECIPE" CBUILDROOT="$SYSROOT" CROSS_COMPILE=llvm-
    export PKG_CONFIG_SYSROOT_DIR="$SYSROOT"
    export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/pkgconfig:$SYSROOT/usr/share/pkgconfig"
    export JOBS="${JOBS:-$(nproc)}" SAMUFLAGS="-j${JOBS:-$(nproc)}" NINJAFLAGS="-j${JOBS:-$(nproc)}"
    unset CC CXX LD CFLAGS CXXFLAGS CPPFLAGS LDFLAGS
    # The recipe's abuild-meson call, plus the clang cross file (later cross
    # files override earlier ones; abuild-meson's own sets strip and host_machine).
    abuild-meson() { command abuild-meson --cross-file="$CROSSFILE" "$@"; }
    default_prepare() {
        local p
        cd "$builddir"
        for p in "${R_patches[@]}"; do
            echo "  patch ${patch_args:--p1} $p"
            # shellcheck disable=SC2086
            patch ${patch_args:--p1} -N -i "$srcdir/$p" < /dev/null > "$WORK/patch.log" 2>&1 ||
                { cat "$WORK/patch.log" >&2; echo "patch failed: $p" >&2; return 1; }
            if grep -q 'with fuzz\|offset' "$WORK/patch.log"; then
                echo "  WARNING: $p does not apply cleanly:" >&2
                grep 'with fuzz\|offset' "$WORK/patch.log" | sed 's/^/    /' >&2
            fi
        done
        if find . -name '*.rej' | grep -q .; then echo "patch rejects left in $builddir" >&2; return 1; fi
    }
    cd "$RECIPE"
    # shellcheck source=/dev/null
    . "$APKBUILD"
    cd "$builddir"
    if declare -F prepare >/dev/null; then prepare; else default_prepare; fi
    cd "$builddir"; build
    cd "$builddir"; package
)
rc=$?
set -e
((rc == 0)) || die "prepare/build/package failed (exit $rc)"

# --- 5. .PKGINFO and the apk -------------------------------------------------------
msg "package $PKG.apk"
ctl="$WORK/control"
mkdir -p "$ctl"
cd "$pkgdir"
if find . -type l | while read -r l; do
        t="$(readlink "$l")"; [[ "$t" == /* ]] && p="$pkgdir$t" || p="$(dirname "$l")/$t"
        [[ -e "$p" ]] || { echo "dangling symlink $l -> $t" >&2; echo x; }
    done | grep -q x; then
    die "symlinks to other packages are not traced by the cross build"
fi
size="$(find . -type f -exec stat -c '%d:%i %s' -- {} + | awk '!x[$1]++ {s += $2} END {printf "%d\n", s}')"
((size > 0)) || size=1
commit=""; epoch=""
if git -C "$RECIPE" ls-files --error-unmatch APKBUILD >/dev/null 2>&1; then
    commit="$(git -C "$RECIPE" rev-list -n 1 HEAD -- "$RECIPE")"
    [[ -z "$commit" ]] || epoch="$(git -C "$RECIPE" log -1 --format=%cd --date=unix "$commit" -- "$RECIPE")"
fi
export SOURCE_DATE_EPOCH="${epoch:-$(stat -c %Y "$APKBUILD")}"
[[ -z "$(git -C "$RECIPE" status --porcelain -- . 2>/dev/null)" ]] || echo "WARNING: $RECIPE has uncommitted changes"

# so: provides from the library dirs abuild scans (/lib, /usr/lib, ldpath),
# named so:<sonameprefix><soname> when the recipe sets sonameprefix, as abuild
# does: a private copy of a library then cannot satisfy depends on the system's.
scan=("$pkgdir/lib" "$pkgdir/usr/lib")
IFS=: read -ra ldp <<< "$R_ldpath"
for d in "${ldp[@]}"; do [[ -z "$d" ]] || scan+=("$pkgdir$d"); done
existing=(); for d in "${scan[@]}"; do [[ -d "$d" ]] && existing+=("$d"); done
rpaths="$(scanelf --quiet --recursive --rpath . | awk '{print $1}' | tr ':' '\n' | grep -v '^$' | sort -u || true)"
[[ -z "$rpaths" ]] || die "RPATH/RUNPATH entries are not traced by the cross build: $rpaths"
provides_so="$(
    { ((${#existing[@]})) && scanelf --nobanner --soname "${existing[@]}"; } | while read -r _ soname file; do
        sover=0
        if [[ -z "$file" ]]; then file="$soname"; soname="${soname##*/}"; fi
        case "$soname" in *.so|*.so.[0-9]*|*.c32) ;; *) continue ;; esac
        case "$file" in *.so.[0-9]*) sover="${file##*.so.}" ;; esac
        apk version --check --quiet "$sover" || die "$file: library version $sover is invalid"
        echo "$R_sonameprefix$soname $sover"
    done | awk '{ if (so[$1] == 0) so[$1] = $2 } END { for (i in so) print "so:" i "=" so[i] }' | sort -u
)"
dupes="$(cut -d= -f1 <<< "$provides_so" | uniq -d)"
[[ -z "$dupes" ]] || die "provides multiple versions of the same shared object: $dupes"
provides_cmd="$(for i in bin/* sbin/* usr/bin/* usr/sbin/*; do
    [[ -L "$i" || ( -x "$i" && -f "$i" ) ]] || continue
    case "$i" in *[!]a-zA-Z0-9._+,:/[-]*) continue ;; esac
    echo "cmd:${i##*/}=$R_pkgver-r$R_pkgrel"
done)"
# The package's own libraries are not depends, with or without the prefix.
own="$(while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    p="${p#so:}"; p="${p%%=*}"; echo "${p#"$R_sonameprefix"}"
done <<< "$provides_so")"
needs="$(scanelf --nobanner --recursive --needed --etype ET_DYN,ET_EXEC . | awk -F '[ ]' '{print $2}' |
    tr ',' '\n' | grep -v '^$' | sort -u | grep -vxF -f <(echo "$own"; echo) || true)"
autodeps=()
for so in $needs; do
    apk_root "$SYSROOT" info --quiet -e "so:$so" >/dev/null ||
        die "no package in the sysroot provides so:$so (add its -dev package to makedepends)"
    autodeps+=("so:$so")
done
[[ ! -d usr/lib/pkgconfig && ! -d usr/share/pkgconfig ]] ||
    die "pkg-config files under /usr are not traced by the cross build"
if compgen -G 'usr/lib/python3*/site-packages' >/dev/null; then
    die "python modules are not traced by the cross build"
fi

{
    echo "# Generated by nura camera-lib (scripts/camera_lib_build.sh), abuild layout"
    cat <<EOF
pkgname = $R_pkgname
pkgver = $R_pkgver-r$R_pkgrel
pkgdesc = $R_pkgdesc
url = $R_url
builddate = $SOURCE_DATE_EPOCH
packager = Unknown
size = $size
arch = $CARCH
origin = $R_pkgname
commit = $commit
EOF
    [[ -z "$R_maintainer" ]] || echo "maintainer = $R_maintainer"
    [[ -z "$R_replaces_priority" ]] || echo "replaces_priority = $R_replaces_priority"
    [[ -z "$R_provider_priority" ]] || echo "provider_priority = $R_provider_priority"
    echo "license = $(echo $R_license)"
    for i in "${R_replaces[@]}"; do echo "replaces = $i"; done
    for i in "${R_depends[@]}"; do [[ "$i" == "$R_pkgname" ]] || echo "depend = $i"; done
    for i in "${R_provides[@]}"; do echo "provides = $i"; done
    [[ -z "$R_install_if" ]] || echo "install_if = $(echo $R_install_if)"
    echo "# automatically detected:"
    { [[ -z "$provides_so" ]] || echo "$provides_so"; [[ -z "$provides_cmd" ]] || echo "$provides_cmd"; } |
        sed 's/^/provides = /' | sort -u
    for i in "${autodeps[@]}"; do echo "depend = $i"; done | sort -u
} > "$ctl/.PKGINFO"

apk_tar() {
    tar --format=posix --pax-option=exthdr.name=%d/PaxHeaders/%f,atime:=0,ctime:=0 \
        --no-recursion --null -f - -c --mtime="@$SOURCE_DATE_EPOCH" \
        --owner=root:0 --group=root:0 "$@"
}
# abuild-tar must read a pipe, as in abuild: with a regular file on stdin it
# writes a truncated tar. `--hash` exits 1 at the normal end of its input
# (abuild runs it without pipefail and never sees that), so its exit status is
# ignored and the output checked instead: every entry, one checksum per file
# and symlink.
( cd "$pkgdir"; set -- *; [[ "$1" == '*' ]] || find "$@" -print0 ) | LC_ALL=C sort -z |
    (cd "$pkgdir" && apk_tar -T - --xattrs --xattrs-exclude=security.selinux) |
    { abuild-tar --hash || true; } > "$ctl/data.hashed.tar"
nentries="$(cd "$pkgdir" && find . -mindepth 1 | wc -l)"
nhashed="$(cd "$pkgdir" && find . -type f -o -type l | wc -l)"
ntar="$(tar -tf "$ctl/data.hashed.tar" | wc -l)" || die "abuild-tar --hash wrote a broken tar"
nsums="$(grep -ac 'APK-TOOLS.checksum.SHA1=' "$ctl/data.hashed.tar" || true)"
((ntar == nentries && nsums == nhashed)) ||
    die "abuild-tar --hash: $ntar of $nentries entries, $nsums checksums for $nhashed files"
gzip -n -9 < "$ctl/data.hashed.tar" > "$ctl/data.tar.gz"
echo "datahash = $(sha256sum "$ctl/data.tar.gz" | cut -d' ' -f1)" >> "$ctl/.PKGINFO"
(cd "$ctl" && printf '.PKGINFO\0' | apk_tar -T - | abuild-tar --cut > control.cut.tar)
# --cut drops the end-of-archive blocks; add them back to read .PKGINFO again.
cat "$ctl/control.cut.tar" <(head -c 1024 /dev/zero) | tar -xOf - .PKGINFO | cmp -s - "$ctl/.PKGINFO" ||
    die "abuild-tar --cut lost .PKGINFO"
gzip -n -9 < "$ctl/control.cut.tar" > "$ctl/control.tar.gz"
cat "$ctl/control.tar.gz" "$ctl/data.tar.gz" > "$OUT/$PKG.apk.part"
mv "$OUT/$PKG.apk.part" "$OUT/$PKG.apk"
cp "$ctl/.PKGINFO" "$OUT/$PKG.PKGINFO"
sed -n '/^depend =\|^provides =/p' "$ctl/.PKGINFO" | sed 's/^/  /'

# --- 6. install into a fresh aarch64 root and check NEEDED ---------------------------
msg "verify: apk add into a fresh aarch64 Alpine edge root"
VROOT="$STATE/verify-root"
new_root "$VROOT"
apk_root "$VROOT" --initdb --usermode --allow-untrusted add --no-scripts -q "$OUT/$PKG.apk" ||
    die "apk could not install $PKG.apk with its depends from Alpine edge"
apk_root "$VROOT" info -e "$R_pkgname" >/dev/null || die "$R_pkgname is not installed in $VROOT"
mapfile -t files < <(cd "$pkgdir" && find . -type f | sed 's|^\.||' | LC_ALL=C sort)
libdirs=(); for d in "${ldp[@]}"; do [[ -z "$d" ]] || libdirs+=(--libdir "$d"); done
python3 -I "$TOOL" needed "$VROOT" "${files[@]}" "${libdirs[@]}" \
    > "$OUT/$PKG.needed.txt" || { cat "$OUT/$PKG.needed.txt"; die "NEEDED check failed"; }
tail -1 "$OUT/$PKG.needed.txt"

apk_size="$(stat -c %s "$OUT/$PKG.apk")"
# scripts/nura_container.sh mounts the output from the build disk; name the
# path the host sees.
host_out="$OUT"
[[ -z "${NURA_DISK_TREE:-}" ]] || host_out="$NURA_DISK_TREE/${OUT#"$REPO"/}"
msg "done: $host_out/$PKG.apk ($apk_size bytes, sha256 $(sha256sum "$OUT/$PKG.apk" | cut -d' ' -f1))"
cat <<EOF
Test on the phone (unsigned package, hence --allow-untrusted):
  scp $host_out/$PKG.apk user@172.16.42.1:/tmp/
  ssh -t user@172.16.42.1 'sudo apk add --allow-untrusted /tmp/$PKG.apk && sync'
Rollback: reinstall the previous $R_pkgname apk the same way (sudo apk add --allow-untrusted <old apk> && sync).
EOF
