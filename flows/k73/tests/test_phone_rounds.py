# SPDX-License-Identifier: GPL-2.0-only
"""Grading and stop rules of the restart test that runs on the phone."""
import pathlib
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import phone_rounds as pr

CLEAN = "systemd-logind: System is rebooting.\nReached target System Reboot.\nsystemd-journald: Journal stopped\n"
CUT = "systemd-logind: System is rebooting.\nStopping User Login Management...\n"


def state(**kw):
    return {"rounds": 2, "wait": 2400, "done": 0, "bad": 0, "armed": "a", "info": "i", "end": "", "boot": "a", **kw}


class Rounds(unittest.TestCase):
    def step(self, s, boot, log=CLEAN):
        notes = pr.after_boot(s, boot, lambda b: log)
        return s, notes

    def test_verdicts(self):
        self.assertEqual([pr.verdict(x) for x in (CLEAN, CUT, "")],
                         ["clean", "CUT SHORT", "NO RESTART IN THE LOG"])

    def test_clean_round_goes_on_and_last_one_ends(self):
        s, notes = self.step(state(), "b")
        self.assertEqual((s["done"], s["bad"], s["end"], s["armed"], s["boot"]), (1, 0, "", "", "b"))
        self.assertIn("round 1: clean", notes[0])
        s["armed"] = "b"
        self.assertEqual(self.step(s, "c")[0]["end"], "all rounds done")

    def test_failure_ends_the_test(self):
        for log in (CUT, ""):
            s, _ = self.step(state(), "b", log)
            self.assertEqual((s["bad"], s["end"]), (1, "a restart failed"))

    def test_slow_start_is_noted_and_counted(self):
        s = state(rtc=1000, rounds=3)
        notes = pr.after_boot(s, "b", lambda b: CLEAN, 1000 + 2830 + 30, 30)
        self.assertIn("SLOW START, 47 min", notes[0])
        self.assertEqual((s["slow"], s["bad"], s["end"]), (1, 0, ""))
        self.assertEqual(pr.start_note(1000, 1070, 30), "next start after 40 s")
        self.assertEqual(pr.start_note(1000, 40, 30), "start time unknown")
        self.assertEqual(pr.start_note(0, 1070, 30), "start time unknown")

    def test_no_restart_loop(self):
        self.assertEqual(self.step(state(armed=""), "b")[0]["end"], "the phone restarted without being asked")
        self.assertEqual(self.step(state(), "a")[0]["end"], "the phone did not restart when asked")
        self.assertEqual(self.step(state(armed=""), "a")[0]["end"], "")


if __name__ == "__main__":
    unittest.main()
