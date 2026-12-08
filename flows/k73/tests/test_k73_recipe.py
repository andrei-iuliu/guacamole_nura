# SPDX-License-Identifier: GPL-2.0-only
"""Read-only checks of the 7.3 recipe: pins, required config, safety patches."""
import hashlib
import pathlib
import re
import subprocess
import unittest

K73 = pathlib.Path(__file__).resolve().parents[1]
RECIPE = K73 / "linux-postmarketos-qcom-sm8150"
VENUS = K73 / "optional/venus"
CONFIG = "config-postmarketos-qcom-sm8150.aarch64"


def sha512(path):
    return hashlib.sha512(path.read_bytes()).hexdigest()


def apkbuild(var):
    out = subprocess.run(["sh", "-c", '. "$1"; eval "printf %s \\"\\$$2\\""', "sh",
                          str(RECIPE / "APKBUILD"), var],
                         check=True, capture_output=True, text=True).stdout
    return [line.strip() for line in out.splitlines() if line.strip()]


class Recipe(unittest.TestCase):
    def test_sources_and_sums_agree(self):
        sources = [s.rsplit("/", 1)[-1] for s in apkbuild("source")]
        sums = dict(reversed(line.split()) for line in apkbuild("sha512sums"))
        self.assertEqual(sources, list(sums))
        self.assertEqual(sources[0], "linux-7.3.8.tar.xz")
        self.assertEqual(sources[2:], sorted(p.name for p in RECIPE.glob("*.patch")))
        for name in sources[1:]:
            self.assertEqual(sha512(RECIPE / name), sums[name], name)

    def test_venus_set_is_pinned(self):
        sums = dict(reversed(line.split()) for line in
                    (VENUS / "SHA512SUMS").read_text().splitlines())
        patches = sorted("patches/" + p.name for p in (VENUS / "patches").iterdir())
        self.assertEqual(patches, sorted(n for n in sums if n.startswith("patches/")))
        for name in patches:
            self.assertEqual(sha512(VENUS / name), sums[name], name)

    def test_release_differs_from_rc4(self):
        # A separate module directory is what keeps 7.0 bootable.
        self.assertIn('CONFIG_LOCALVERSION="-sm8150-guacamole-rc5"\n',
                      (RECIPE / CONFIG).read_text())
        self.assertIn("NURA_KERNEL_RELEASE=7.3.8-sm8150-guacamole-rc5",
                      (K73 / "build.sh").read_text())

    def test_safety_patches_present(self):
        # UFS HS-G3 cap, charger limits, modem rail vote, rmtfs guard pages,
        # no RPMh rail reads.
        numbers = {p.name[:4] for p in RECIPE.glob("*.patch")}
        self.assertLessEqual({"0010", "0011", "0032", "0044", "0081", "0083"}, numbers)

    def test_config_keeps_the_phone_drivers(self):
        config = (RECIPE / CONFIG).read_text()
        for name in ("QCOM_GUACAMOLE_MSS_VOTE", "VIDEO_QCOM_CAMSS", "VIDEO_QCOM_VENUS",
                     "VIDEO_IMX471", "VIDEO_QCOM_HOTDOG_POPUP", "QCOM_IPA", "ATH10K_SNOC",
                     "CHARGER_QCOM_SMB2", "SCSI_UFS_QCOM", "INPUT_GOODIX_FP", "PM_DEBUG"):
            self.assertRegex(config, re.compile(rf"^CONFIG_{name}=[ym]$", re.M), name)


if __name__ == "__main__":
    unittest.main()
