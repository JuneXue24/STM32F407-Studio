"""Check only the synthetic NOR log verifier, including incomplete and inconsistent reports."""
from pathlib import Path
import runpy
import unittest


LAB = runpy.run_path(str(Path(__file__).resolve().parents[2] / "Scripts/check-smartlock-nor-cuts.py"))
verify = LAB["verify"]


def example(exponent):
    lines = []
    expected = ["NORCUT_page_program 000200 256 4", "NORCUT_sector_erase 001000 4096 2048",
                "NORCUT_status_write 000000 2 0"]
    for i in range(5):
        lines.extend([hex(0x2501+i), hex(0xef4000+exponent), hex(3 if i < 4 else 28), "0x800"])
        if i < 3:
            lines.append(expected[i])
        lines.append(f"NORCOUNTS_ {[21, 13, 63, 63, 84][i]} {0 if i < 2 else 10} 0 0 0 0 {0 if i < 3 else 28}")
    return "\n".join(lines)


class NORCutTests(unittest.TestCase):
    def test_complete_reports(self):
        for exponent in range(21, 25):
            verify(example(exponent), exponent)

    def test_truncated_or_inconsistent(self):
        valid = example(21)
        self.assertRaises(ValueError, verify, valid, 22)
        for i in range(len(valid.splitlines())):
            changed = valid.splitlines()
            del changed[i]
            self.assertRaises(ValueError, verify, "\n".join(changed), 21)
        for before, after in [("0x2502", "0x2503"), ("0x800", "0x803"), ("256 4", "256 8"),
                              ("4096 2048", "4096 4096"), ("000000 2 0", "000000 2 1"),
                              ("10 0 0 0 0 28", "10 1 0 0 0 28"), ("0x1c", "0x0"),
                              ("21 0", "bad 0"), ("63 10", "63 9"), ("0x3", "0x1")]:
            self.assertIn(before, valid)
            self.assertRaises(ValueError, verify, valid.replace(before, after, 1), 21)
        self.assertRaises(ValueError, verify, valid + "\n[WARNING] synthetic", 21)
