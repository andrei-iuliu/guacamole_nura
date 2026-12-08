# SPDX-License-Identifier: GPL-2.0-only
"""Rules and arithmetic of the battery drain measurement."""
import pathlib
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import drain

PAUSED = "sdp 5000 900 4.5 USB port | state=ok: input suspended: charge window 75-80%"


class Drain(unittest.TestCase):
    def test_when_a_run_counts(self):
        for source in ("", "none", PAUSED):
            self.assertEqual(drain.problem(source, "Discharging", "disabled"), "")
        self.assertIn("not paused", drain.problem("sdp 5000 900 4.5 USB port | state=ok", "Discharging", "disabled"))
        self.assertIn("Charging", drain.problem(PAUSED, "Charging", "disabled"))
        self.assertEqual(drain.problem("", "Discharging", "enabled"), "screen on")

    def test_result(self):
        used, ma, pct = drain.result([(0, 2500000), (1800, 2460000), (3600, 2400000)], 3200000)
        self.assertEqual((used, ma, round(pct, 3)), (100, 100, 3.125))

    def test_interrupts_are_summed_over_all_cpus(self):
        text = "      CPU0 CPU1\n 11:  5  7  GICv3 19 Level arch_timer\nIPI0:  1  2  Rescheduling\nErr: 0\n"
        self.assertEqual(drain.interrupts(text), {"11: GICv3 19 Level arch_timer": 12, "IPI0: Rescheduling": 3, "Err: ": 0})


if __name__ == "__main__":
    unittest.main()
