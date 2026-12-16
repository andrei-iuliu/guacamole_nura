"""scripts/apkbuild_cross.py: APKBUILD parsing and the NEEDED check (./nura camera-lib)."""
import hashlib
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "scripts"))
import apkbuild_cross as ac  # noqa: E402

RECIPE = REPO / "flows/local-storage/device/testing/rear-camera/libcamera-rear"

FIXTURE = """\
# Maintainer: Someone <someone@example.invalid>
pkgname=demo-lib
pkgver=1.2.3
pkgrel=4
pkgdesc="Demo library"
url="https://example.invalid/"
arch="aarch64 x86_64"
license="MIT"
depends="bash"
makedepends="meson ninja foo-dev
	linux-headers"
options="!strip !check"
ldpath="/opt/demo/lib"
source="https://example.invalid/dl/demo-v$pkgver.tar.gz
	renamed.tar.gz::https://example.invalid/other.tar.gz
	0002-second.patch
	0001-first.patch
	helper.sh
"
builddir="$srcdir/demo-v$pkgver"

build() {
	abuild-meson -Dfoo=enabled \\
		-Dbar=false . output
	meson compile -C output
}

package() {
	DESTDIR="$pkgdir" meson install --no-rebuild -C output
}
"""


def sums_block(files: dict) -> str:
    return 'sha512sums="\n' + "".join(
        f"{hashlib.sha512(data).hexdigest()}  {name}\n" for name, data in files.items()) + '"\n'


class ApkbuildParseTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.files = {"demo-v1.2.3.tar.gz": b"tarball", "renamed.tar.gz": b"other",
                      "0002-second.patch": b"p2", "0001-first.patch": b"p1", "helper.sh": b"h"}

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, text: str) -> Path:
        p = self.dir / "APKBUILD"
        p.write_text(text)
        return p

    def test_fixture_fields(self):
        info = ac.read_apkbuild(self.write(FIXTURE + sums_block(self.files)), workdir="/W")
        self.assertEqual((info["pkgname"], info["pkgver"], info["pkgrel"]), ("demo-lib", "1.2.3", "4"))
        self.assertEqual(info["depends"], ["bash"])
        self.assertEqual(info["makedepends"], ["meson", "ninja", "foo-dev", "linux-headers"])
        self.assertEqual(info["options"], ["!strip", "!check"])
        self.assertEqual(info["ldpath"], "/opt/demo/lib")
        self.assertEqual(info["sonameprefix"], "")
        self.assertEqual(info["builddir"], "/W/src/demo-v1.2.3")
        self.assertEqual(info["maintainer"], "Someone <someone@example.invalid>")
        self.assertEqual(info["source"][0], "https://example.invalid/dl/demo-v1.2.3.tar.gz")
        self.assertEqual(info["functions"], ["build", "package"])
        # Patches stay in source= order, not sorted by name.
        self.assertEqual(ac.patches(info), ["0002-second.patch", "0001-first.patch"])
        self.assertEqual([ac.filename_from_uri(s) for s in info["source"]], list(self.files))
        self.assertTrue(ac.is_remote(info["source"][1]))
        self.assertEqual(ac.uri_of(info["source"][1]), "https://example.invalid/other.tar.gz")
        self.assertFalse(ac.is_remote("helper.sh"))

    def test_missing_and_extra_checksums(self):
        partial = dict(self.files)
        del partial["helper.sh"]
        with self.assertRaisesRegex(ac.RecipeError, "no sha512sums for: helper.sh"):
            ac.read_apkbuild(self.write(FIXTURE + sums_block(partial)))
        extra = dict(self.files, **{"stray.patch": b"x"})
        with self.assertRaisesRegex(ac.RecipeError, "not in source=: stray.patch"):
            ac.read_apkbuild(self.write(FIXTURE + sums_block(extra)))

    def test_rejects_unsupported_recipes(self):
        text = FIXTURE + sums_block(self.files)
        with self.assertRaisesRegex(ac.RecipeError, "subpackages"):
            ac.read_apkbuild(self.write(text + 'subpackages="$pkgname-dev"\n'))
        with self.assertRaisesRegex(ac.RecipeError, "does not build for aarch64"):
            ac.read_apkbuild(self.write(text.replace('arch="aarch64 x86_64"', 'arch="x86_64"')))
        with self.assertRaisesRegex(ac.RecipeError, "pkgrel"):
            ac.read_apkbuild(self.write(text.replace("pkgrel=4", "pkgrel=x")))
        with self.assertRaisesRegex(ac.RecipeError, "malformed"):
            ac.parse_sums("abc  file")

    def test_verify_sources(self):
        apkbuild = self.write(FIXTURE + sums_block(self.files))
        dist = self.dir / "dist"
        dist.mkdir()
        for name, data in self.files.items():
            (dist if name.endswith(".tar.gz") else self.dir).joinpath(name).write_bytes(data)
        info = ac.read_apkbuild(apkbuild)
        self.assertEqual(ac.verify_sources(info, dist), [])
        (self.dir / "0001-first.patch").write_bytes(b"changed")
        (dist / "renamed.tar.gz").unlink()
        problems = ac.verify_sources(info, dist)
        self.assertEqual(len(problems), 2)
        self.assertIn("sha512 mismatch: 0001-first.patch", problems)

    def test_info_cli_is_shell(self):
        apkbuild = self.write(FIXTURE + sums_block(self.files))
        out = subprocess.run([sys.executable, str(REPO / "scripts/apkbuild_cross.py"), "info",
                              str(apkbuild), "--workdir", "/W"], check=True,
                             capture_output=True, text=True).stdout
        shown = subprocess.run(["bash", "-c", out + 'echo "$R_pkgver-r$R_pkgrel|${R_patches[1]}|'
                                '${#R_source[@]}|$R_builddir|$R_pkgdesc"'],
                               check=True, capture_output=True, text=True).stdout.strip()
        self.assertEqual(shown, "1.2.3-r4|0001-first.patch|5|/W/src/demo-v1.2.3|Demo library")

    def test_sonameprefix_reaches_the_build(self):
        """camera_lib_build.sh names so: provides from R_sonameprefix, as abuild does."""
        text = FIXTURE.replace('ldpath="/opt/demo/lib"\n',
                               'ldpath="/opt/demo/lib"\nsonameprefix="$pkgname:"\n')
        apkbuild = self.write(text + sums_block(self.files))
        self.assertEqual(ac.read_apkbuild(apkbuild)["sonameprefix"], "demo-lib:")
        out = subprocess.run([sys.executable, str(REPO / "scripts/apkbuild_cross.py"), "info",
                              str(apkbuild)], check=True, capture_output=True, text=True).stdout
        shown = subprocess.run(["bash", "-c", out + 'echo "so:${R_sonameprefix}libdemo.so.1"'],
                               check=True, capture_output=True, text=True).stdout.strip()
        self.assertEqual(shown, "so:demo-lib:libdemo.so.1")

    def test_real_recipe(self):
        """The libcamera-rear recipe parses and its checksums match its local files."""
        info = ac.read_apkbuild(RECIPE / "APKBUILD")
        self.assertEqual(info["pkgname"], "libcamera-rear")
        self.assertEqual(info["ldpath"], "/opt/nura-rear-camera/lib")
        # Same sonames as the system libcamera 0.8: provided under a prefix.
        self.assertEqual(info["sonameprefix"], "libcamera-rear:")
        self.assertIn("!strip", info["options"])
        self.assertTrue(ac.is_remote(info["source"][0]))
        self.assertTrue(ac.patches(info))
        problems = ac.verify_sources(info, self.dir)  # empty distdir: only the tarball is missing
        self.assertEqual(problems, [f"missing {self.dir}/{ac.filename_from_uri(info['source'][0])}"])


def tiny_elf(needed: list, runpath: str = "", machine: int = ac.EM_AARCH64) -> bytes:
    """A minimal ELF64 shared object with a PT_LOAD, a PT_DYNAMIC and DT_NEEDED entries."""
    strtab = b"\0"
    offsets = []
    for name in needed + ([runpath] if runpath else []):
        offsets.append(len(strtab))
        strtab += name.encode() + b"\0"
    dyn = b"".join(struct.pack("<qQ", ac.DT_NEEDED, o) for o in offsets[:len(needed)])
    if runpath:
        dyn += struct.pack("<qQ", ac.DT_RUNPATH, offsets[-1])
    str_off = 64 + 2 * 56
    dyn_off = str_off + len(strtab)
    dyn += struct.pack("<qQ", ac.DT_STRTAB, str_off) + struct.pack("<qQ", 0, 0)
    total = dyn_off + len(dyn)
    hdr = b"\x7fELF" + bytes([2, 1, 1]) + bytes(9)
    hdr += struct.pack("<HHIQQQIHHHHHH", 3, machine, 1, 0, 64, 0, 0, 64, 56, 2, 64, 0, 0)
    ph = struct.pack("<IIQQQQQQ", ac.PT_LOAD, 5, 0, 0, 0, total, total, 0x1000)
    ph += struct.pack("<IIQQQQQQ", ac.PT_DYNAMIC, 6, dyn_off, dyn_off, dyn_off, len(dyn), len(dyn), 8)
    return hdr + ph + strtab + dyn


class NeededCheckTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        for d in ("lib", "usr/lib", "opt/x/lib", "opt/x/bin", "usr/libexec"):
            (self.root / d).mkdir(parents=True)
        (self.root / "lib/ld-musl-aarch64.so.1").write_bytes(b"musl")
        (self.root / "lib/libc.musl-aarch64.so.1").symlink_to("ld-musl-aarch64.so.1")
        (self.root / "usr/lib/libstdc++.so.6.0.34").write_bytes(b"x")
        (self.root / "usr/lib/libstdc++.so.6").symlink_to("/usr/lib/libstdc++.so.6.0.34")
        (self.root / "opt/x/lib/libpriv.so.1").write_bytes(b"x")

    def tearDown(self):
        self.tmp.cleanup()

    def test_resolves_and_reports(self):
        (self.root / "opt/x/bin/tool").write_bytes(
            tiny_elf(["libpriv.so.1", "libstdc++.so.6", "libc.musl-aarch64.so.1"]))
        (self.root / "opt/x/bin/script").write_text("#!/bin/sh\n")
        dyn = ac.elf_dynamic(self.root / "opt/x/bin/tool")
        self.assertEqual(dyn["needed"], ["libpriv.so.1", "libstdc++.so.6", "libc.musl-aarch64.so.1"])
        report, problems = ac.check_needed(self.root, ["/opt/x/bin/tool", "/opt/x/bin/script"], ["/opt/x/lib"])
        self.assertEqual(problems, [])
        self.assertEqual(len(report), 3)
        self.assertIn("ok   /opt/x/bin/tool: libpriv.so.1 -> /opt/x/lib (LD_LIBRARY_PATH)", report)

    def test_missing_library_and_wrong_machine(self):
        (self.root / "opt/x/bin/tool").write_bytes(tiny_elf(["libpriv.so.1", "libgone.so.3"]))
        (self.root / "opt/x/bin/x86").write_bytes(tiny_elf([], machine=62))
        report, problems = ac.check_needed(self.root, ["/opt/x/bin/tool", "/opt/x/bin/x86",
                                                       "/opt/x/bin/absent"], [])
        self.assertIn("/opt/x/bin/tool: NEEDED libpriv.so.1 not found", problems)
        self.assertIn("/opt/x/bin/tool: NEEDED libgone.so.3 not found", problems)
        self.assertIn("/opt/x/bin/x86: e_machine 62, not aarch64", problems)
        self.assertIn("/opt/x/bin/absent: not installed", problems)

    def test_runpath_origin(self):
        (self.root / "usr/libexec/helper").write_bytes(tiny_elf(["libpriv.so.1"], runpath="$ORIGIN/../../opt/x/lib"))
        report, problems = ac.check_needed(self.root, ["/usr/libexec/helper"], [])
        self.assertEqual(problems, [])
        self.assertIn("(runpath)", report[0])


if __name__ == "__main__":
    unittest.main()
