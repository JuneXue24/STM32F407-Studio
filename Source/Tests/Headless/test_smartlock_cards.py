"""Portable checks on the deck lesson's validators. No emulation in this file."""
from pathlib import Path
import runpy
import struct
import unittest


LAB = runpy.run_path(str(Path(__file__).resolve().parents[2] / "Scripts/check-smartlock-cards.py"))
check_cpu, check_trace = LAB["check_cpu"], LAB["check_trace"]


def empty_scan():
    # Three configuration writes, then a REQA without any reply.
    report = struct.pack("<4BIII", 1, 0, 1, 3, 3, 10, 0)
    report += b"".join(struct.pack("<IB", t, tag) for t, tag in [(0, 2), (0, 4), (1000, 6), (1000, 12)])
    rows = [(0, 0, 0), (0, 1, 0)]
    for t, visits in [(0, [-17, -42, -20]), (1000, [-1, -4, -10, -9, 10, -13, -1, 4, -13, 4])]:
        if t:
            rows.append((t, 5, 0))
        for reg in visits:
            rows += [(t, 0, 0), (t, 2, abs(reg)), (t, 3 if reg > 0 else 4, abs(reg)), (t, 1, 0)]
    return report, rows


def pack(rows):
    return b"".join(struct.pack("<IBB", *row) for row in rows)


class CardTests(unittest.TestCase):
    def test_select_halt_remove_reinsert_and_change(self):
        words = [1, 0x522, 0x12345678, 4, 0, 2, 1, 0, 1, 0, 3, 1, 0, 1, 0,
                 4, 0x522, 0x12345678, 4, 0, 5, 0x522, 0x20261228, 4, 0]
        self.assertEqual(check_cpu("AA-AB", words).count(11), 3)
        for i in range(len(words)):
            changed = words.copy()
            changed[i] ^= 1
            self.assertRaises(ValueError, check_cpu, "AA-AB", changed)
        self.assertRaises(ValueError, check_cpu, "AA-AB", words[:-1])
        self.assertRaises(ValueError, check_cpu, "AA-AC", words)

    def test_boot_edges_and_same_time_spi(self):
        report, rows = empty_scan()
        for trace in [rows, rows[2:]]:
            self.assertEqual(check_trace("-", [2, 4, 6, 12], report, pack(trace)), (trace, 3, 10))

    def test_invalid_register_direction_time_and_chip_select(self):
        report, rows = empty_scan()
        for i, row in [(0, (0, 0, 1)), (4, (0, 3, 17)), (14, (999, 5, 0)), (14, (1000, 5, 1)),
                       (16, (1000, 2, 64)), (19, (999, 0, 0)), (19, (1000, 5, 0))]:
            changed = rows.copy()
            changed[i] = row
            self.assertRaises(ValueError, check_trace, "-", [2, 4, 6, 12], report, pack(changed))
        for invalid in [pack(rows[:-1]), pack(rows)[:-1], pack(rows[:4] + rows[:2] + rows[4:])]:
            self.assertRaises(ValueError, check_trace, "-", [2, 4, 6, 12], report, invalid)
        for i in [0, 1, 2, 3, 4, 8, 12, 20, 25, 30, 35]:
            changed = bytearray(report)
            changed[i] ^= 1
            self.assertRaises(ValueError, check_trace, "-", [2, 4, 6, 12], changed, pack(rows))
