#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""APKBUILD helpers for the rootless cross build (./nura camera-lib).

    apkbuild_cross.py info APKBUILD              shell assignments of the metadata
    apkbuild_cross.py sources APKBUILD DISTDIR   verify every source against sha512sums
    apkbuild_cross.py needed ROOT FILE... [--libdir DIR]
                                                 check that each ELF's NEEDED libraries
                                                 resolve inside ROOT

The APKBUILD is read the way abuild reads it: bash sources it (with srcdir,
pkgdir and startdir set) and the variables are printed back, so $pkgver in
source= and builddir= expand exactly as in abuild. Nothing is copied out of the
recipe by hand: pkgver, pkgrel, source, sha512sums and depends all come from it.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import shlex
import struct
import subprocess
import sys
from pathlib import Path

# Variables abuild takes from an APKBUILD and that the cross build uses.
FIELDS = (
    "pkgname", "pkgver", "pkgrel", "pkgdesc", "url", "arch", "license",
    "depends", "makedepends", "makedepends_build", "makedepends_host",
    "provides", "replaces", "provider_priority", "replaces_priority", "install_if",
    "options", "ldpath", "sonameprefix", "maintainer", "source", "sha512sums", "subpackages",
    "install", "triggers", "builddir", "pkgusers", "pkggroups", "patch_args",
)
LIST_FIELDS = ("arch", "depends", "makedepends", "makedepends_build", "makedepends_host",
               "provides", "replaces", "options", "source", "subpackages", "install",
               "triggers", "pkgusers", "pkggroups")

_DUMP = r'''
set +eu
srcdir="$1/src" pkgdir="$1/pkg" startdir="$2" CARCH="$3" CBUILD_ARCH=x86_64 CTARGET_ARCH="$3"
cd "$startdir" || exit 1
. "$4" || exit 1
shift 4
for v in "$@"; do printf '%s\0%s\0' "$v" "${!v}"; done
for f in prepare build package check; do
    if declare -F "$f" >/dev/null; then printf 'fn_%s\0%s\0' "$f" 1; else printf 'fn_%s\0\0' "$f"; fi
done
'''


class RecipeError(Exception):
    pass


def is_remote(entry: str) -> bool:
    return entry.split("::", 1)[-1].startswith(("http://", "https://", "ftp://"))


def filename_from_uri(entry: str) -> str:
    """abuild's filename_from_uri: 'name::url' gives name, else the URL basename."""
    return entry.split("::", 1)[0].rsplit("/", 1)[-1]


def uri_of(entry: str) -> str:
    return entry.split("::", 1)[-1]


def parse_sums(text: str) -> dict[str, str]:
    """sha512sums lines 'SUM  NAME' to {name: sum}; duplicate names are an error."""
    sums: dict[str, str] = {}
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        parts = line.split(None, 1)
        if len(parts) != 2 or len(parts[0]) != 128:
            raise RecipeError(f"malformed sha512sums line: {line!r}")
        digest, name = parts[0].lower(), parts[1].strip()
        if name in sums:
            raise RecipeError(f"sha512sums lists {name} twice")
        sums[name] = digest
    return sums


def get_maintainer(apkbuild: Path, value: str) -> str:
    if value:
        return value
    for line in apkbuild.read_text(errors="replace").splitlines():
        s = line.lstrip("#").strip()
        if line.startswith("#") and s.lower().startswith("maintainer:"):
            return s.split(":", 1)[1].strip()
    return ""


def read_apkbuild(apkbuild: Path, workdir: str = "/nonexistent", carch: str = "aarch64") -> dict:
    """Source APKBUILD in bash and return its metadata, checked for the cross build."""
    apkbuild = Path(apkbuild).resolve()
    if not apkbuild.is_file():
        raise RecipeError(f"no APKBUILD at {apkbuild}")
    proc = subprocess.run(
        ["bash", "-c", _DUMP, "apkbuild-dump", workdir, str(apkbuild.parent), carch,
         str(apkbuild), *FIELDS],
        capture_output=True, env={"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "LC_ALL": "C"},
    )
    if proc.returncode:
        raise RecipeError(f"sourcing {apkbuild} failed: {proc.stderr.decode(errors='replace').strip()}")
    parts = proc.stdout.decode().split("\0")
    raw = dict(zip(parts[0::2], parts[1::2]))
    info: dict = {}
    for k in FIELDS:
        info[k] = raw.get(k, "").split() if k in LIST_FIELDS else raw.get(k, "").strip()
    info["functions"] = [f for f in ("prepare", "build", "package", "check") if raw.get("fn_" + f)]
    info["maintainer"] = get_maintainer(apkbuild, info["maintainer"])
    info["sums"] = parse_sums(raw.get("sha512sums", ""))
    info["startdir"] = str(apkbuild.parent)
    validate(info, carch)
    return info


def validate(info: dict, carch: str = "aarch64") -> None:
    for k in ("pkgname", "pkgver", "pkgrel"):
        if not info[k]:
            raise RecipeError(f"APKBUILD sets no {k}")
    if not info["pkgrel"].isdigit():
        raise RecipeError(f"pkgrel must be a number, got {info['pkgrel']!r}")
    if not set(info["arch"]) & {carch, "all"} or f"!{carch}" in info["arch"]:
        raise RecipeError(f"arch={' '.join(info['arch'])!r} does not build for {carch}")
    for k in ("subpackages", "install", "triggers", "pkgusers", "pkggroups"):
        if info[k]:
            raise RecipeError(f"{k}= is not supported by the cross build")
    for f in ("build", "package"):
        if f not in info["functions"]:
            raise RecipeError(f"APKBUILD has no {f}()")
    names = [filename_from_uri(s) for s in info["source"]]
    if len(set(names)) != len(names):
        raise RecipeError("source= has two entries with the same file name")
    missing = [n for n in names if n not in info["sums"]]
    if missing:
        raise RecipeError("no sha512sums for: " + ", ".join(missing))
    extra = [n for n in info["sums"] if n not in names]
    if extra:
        raise RecipeError("sha512sums for files not in source=: " + ", ".join(extra))


def patches(info: dict) -> list[str]:
    """Patch file names in source= order, as abuild's default_prepare applies them."""
    return [filename_from_uri(s) for s in info["source"] if filename_from_uri(s).endswith(".patch")]


def shell_assignments(info: dict) -> str:
    """bash assignments: scalars as R_<name>, lists as bash arrays."""
    out = []
    for k in FIELDS:
        if k == "sha512sums":
            continue
        v = info[k]
        if isinstance(v, list):
            out.append(f"R_{k}=({' '.join(shlex.quote(x) for x in v)})")
        else:
            out.append(f"R_{k}={shlex.quote(v)}")
    out.append(f"R_patches=({' '.join(shlex.quote(p) for p in patches(info))})")
    out.append(f"R_source_files=({' '.join(shlex.quote(filename_from_uri(s)) for s in info['source'])})")
    out.append(f"R_functions=({' '.join(info['functions'])})")
    return "\n".join(out) + "\n"


def sha512(path: Path) -> str:
    h = hashlib.sha512()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def verify_sources(info: dict, distdir: Path) -> list[str]:
    """Check each source file (remote ones in distdir, local ones next to the
    APKBUILD) against sha512sums. Returns the problems found."""
    problems = []
    for entry in info["source"]:
        name = filename_from_uri(entry)
        path = (Path(distdir) if is_remote(entry) else Path(info["startdir"])) / name
        if not path.is_file():
            problems.append(f"missing {path}")
        elif sha512(path) != info["sums"][name]:
            problems.append(f"sha512 mismatch: {name}")
    return problems


# --- ELF NEEDED check ---------------------------------------------------------
EM_AARCH64 = 183
PT_LOAD, PT_DYNAMIC = 1, 2
DT_NEEDED, DT_STRTAB, DT_RPATH, DT_RUNPATH = 1, 5, 15, 29


def elf_dynamic(path: Path) -> dict | None:
    """NEEDED/RPATH/RUNPATH of a little-endian ELF64 file; None if not ELF."""
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"\x7fELF":
        return None
    if data[4] != 2 or data[5] != 1:
        raise RecipeError(f"{path}: not a little-endian ELF64 file")
    e_type, e_machine = struct.unpack_from("<HH", data, 16)
    e_phoff, = struct.unpack_from("<Q", data, 32)
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 54)
    loads, dyn = [], None
    for i in range(e_phnum):
        p_type, _, p_offset, p_vaddr, _, p_filesz, _, _ = struct.unpack_from(
            "<IIQQQQQQ", data, e_phoff + i * e_phentsize)
        if p_type == PT_LOAD:
            loads.append((p_vaddr, p_offset, p_filesz))
        elif p_type == PT_DYNAMIC:
            dyn = (p_offset, p_filesz)
    result = {"machine": e_machine, "type": e_type, "needed": [], "rpath": [], "runpath": []}
    if dyn is None:
        return result
    entries, strtab = [], None
    for off in range(dyn[0], dyn[0] + dyn[1], 16):
        tag, val = struct.unpack_from("<qQ", data, off)
        if tag == 0:
            break
        if tag == DT_STRTAB:
            strtab = val
        entries.append((tag, val))
    if strtab is None:
        return result
    base = next((o + strtab - v for v, o, s in loads if v <= strtab < v + s), None)
    if base is None:
        raise RecipeError(f"{path}: DT_STRTAB outside the PT_LOAD segments")

    def string(i: int) -> str:
        return data[base + i:data.index(b"\0", base + i)].decode()

    for tag, val in entries:
        if tag == DT_NEEDED:
            result["needed"].append(string(val))
        elif tag == DT_RPATH:
            result["rpath"] += [p for p in string(val).split(":") if p]
        elif tag == DT_RUNPATH:
            result["runpath"] += [p for p in string(val).split(":") if p]
    return result


def in_root(root: Path, path: str, depth: int = 0) -> Path | None:
    """Resolve an absolute path inside root, following symlinks as the target
    system would (absolute link targets are taken relative to root)."""
    if depth > 40:
        return None
    cur = root
    parts = [p for p in path.split("/") if p not in ("", ".")]
    for i, part in enumerate(parts):
        if part == "..":
            cur = cur.parent if cur != root else root
            continue
        nxt = cur / part
        if nxt.is_symlink():
            target = os.readlink(nxt)
            rest = "/".join(parts[i + 1:])
            base = "/" + str(cur.relative_to(root)) if cur != root else ""
            joined = target if target.startswith("/") else f"{base}/{target}"
            return in_root(root, f"{joined}/{rest}" if rest else joined, depth + 1)
        cur = nxt
    return cur if cur.exists() else None


def musl_paths(root: Path, arch: str = "aarch64") -> list[str]:
    conf = root / f"etc/ld-musl-{arch}.path"
    if conf.is_file():
        return [p for p in conf.read_text().replace("\n", ":").split(":") if p]
    return ["/lib", "/usr/local/lib", "/usr/lib"]


def check_needed(root: Path, files: list[str], libdirs: list[str]) -> tuple[list[str], list[str]]:
    """For each ELF among files (absolute paths inside root) resolve every NEEDED
    library the way musl's loader would, with libdirs as LD_LIBRARY_PATH.
    Returns (report lines, problems)."""
    root = Path(root)
    report, problems = [], []
    default = musl_paths(root)
    for f in files:
        if Path(root, f.lstrip("/")).is_symlink():
            continue
        host = in_root(root, f)
        if host is None or not host.is_file():
            problems.append(f"{f}: not installed")
            continue
        dyn = elf_dynamic(host)
        if dyn is None:
            continue
        if dyn["machine"] != EM_AARCH64:
            problems.append(f"{f}: e_machine {dyn['machine']}, not aarch64")
            continue
        origin = os.path.dirname(f)
        rp = [p.replace("$ORIGIN", origin).replace("${ORIGIN}", origin)
              for p in (dyn["rpath"] if not dyn["runpath"] else [])]
        runp = [p.replace("$ORIGIN", origin).replace("${ORIGIN}", origin) for p in dyn["runpath"]]
        search = [(d, "rpath") for d in rp] + [(d, "LD_LIBRARY_PATH") for d in libdirs] + \
                 [(d, "runpath") for d in runp] + [(d, "default") for d in default]
        for lib in dyn["needed"]:
            hit = None
            for d, how in search:
                p = in_root(root, f"{d}/{lib}")
                if p is not None and p.is_file():
                    hit = (d, how)
                    break
            if hit:
                report.append(f"ok   {f}: {lib} -> {hit[0]} ({hit[1]})")
            else:
                problems.append(f"{f}: NEEDED {lib} not found")
    return report, problems


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("info")
    p.add_argument("apkbuild", type=Path)
    p.add_argument("--workdir", default="/nonexistent")
    p = sub.add_parser("sources")
    p.add_argument("apkbuild", type=Path)
    p.add_argument("distdir", type=Path)
    p = sub.add_parser("needed")
    p.add_argument("root", type=Path)
    p.add_argument("files", nargs="+")
    p.add_argument("--libdir", action="append", default=[])
    p.add_argument("--quiet", action="store_true")
    a = ap.parse_args(argv)
    try:
        if a.cmd == "info":
            sys.stdout.write(shell_assignments(read_apkbuild(a.apkbuild, a.workdir)))
        elif a.cmd == "sources":
            problems = verify_sources(read_apkbuild(a.apkbuild), a.distdir)
            for msg in problems:
                print("ERROR:", msg, file=sys.stderr)
            return 1 if problems else 0
        else:
            report, problems = check_needed(a.root, a.files, a.libdir)
            if not a.quiet:
                print("\n".join(report))
            for msg in problems:
                print("ERROR:", msg, file=sys.stderr)
            elves = len({line.split(":")[0] for line in report})
            print(f"NEEDED check: {len(report)} libraries of {elves} ELF files resolved, "
                  f"{len(problems)} problems")
            return 1 if problems else 0
    except RecipeError as e:
        print("ERROR:", e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
