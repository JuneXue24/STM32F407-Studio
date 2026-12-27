"""Check trace reconstruction on synthetic ring buffers, including wrap and torn records."""
from pathlib import Path
import runpy
import struct
import unittest


LAB = runpy.run_path(str(Path(__file__).resolve().parents[2] / "Scripts/check-smartlock-schedule.py"))
decode = LAB["decode"]
diagnostics = LAB["check_diagnostics"]


def sample(success=True):
    ring = bytearray(784)
    names = ["Start", "IDLE"] * 18
    if success:
        names.extend(["Start", "First", "Second", "IDLE"])
    priority = {"Start": 3, "First": 2, "Second": 1, "IDLE": 0}
    pages = []
    for i, name in enumerate(names):
        p = priority[name]
        struct.pack_into("<4I", ring, 0, 0x31545246, 5000, i+1, 0)
        struct.pack_into("<III12s", ring, 16+(i%32)*24, i//2, 0x20000010+p*128, p, name.encode())
        if i % 2:
            pages.append(bytes(ring))
    return pages + [bytes(ring)]*(37-len(pages))


class ScheduleTests(unittest.TestCase):
    ok = struct.pack("<6I", 1, 215, 216, 218, 1, 1)

    def test_wrap_and_same_tick(self):
        for mode in ["normal", "inverted"]:
            records, stacks = decode(sample(), self.ok, mode)
            self.assertEqual(len(records), 40)
            self.assertEqual(records[0], (1, 0, "Start", 3))
            self.assertEqual(records[1], (2, 0, "IDLE", 0))
            self.assertEqual(stacks, (215, 216, 218))
        for mode, reason in [("silent", 2), ("stuck", 3)]:
            self.assertEqual(len(decode(sample(False), struct.pack("<6I", reason, 200, 0, 0, 0, 0), mode)[0]), 36)

    def test_invalid_header_identity_overlap_and_gap(self):
        for page, offset, value in [(0, 0, 0), (0, 4, 1000), (0, 8, 33), (0, 8, 0xffffffff),
                                    (0, 12, 1), (1, 16, 1), (0, 20, 0x20018000), (0, 24, 4),
                                    (0, 28, 0), (2, 8, 1), (1, 64, 99), (1, 68, 0x20000080)]:
            pages = sample()
            damaged = bytearray(pages[page])
            struct.pack_into("<I", damaged, offset, value)
            pages[page] = bytes(damaged)
            self.assertRaises(ValueError, decode, pages, self.ok, "normal")
        self.assertRaises(ValueError, decode, sample()[1:], self.ok, "normal")
        self.assertRaises(ValueError, decode, sample(), self.ok[:-1], "normal")

    def test_stats_and_mode(self):
        for index in range(6):
            raw = bytearray(self.ok)
            struct.pack_into("<I", raw, index*4, 0)
            self.assertRaises(ValueError, decode, sample(), raw, "normal")
        self.assertRaises(ValueError, decode, sample(), self.ok, "silent")
        self.assertRaises(ValueError, decode, sample(False), self.ok, "normal")

    def test_known_nvics_only(self):
        message = ("[12:34:56.003] [WARNING] nvic: Trying to set the priority for interrupt "
                   "PendSV to 0xFF, but it should be maskable with 0xF0")
        diagnostics(message + "\n" + message.replace("PendSV", "SysTick"))
        for bad in [message+" extra", message+"\n"+message, message.replace("0xFF", "0x80"),
                    message.replace("PendSV", "SVC"), "[ERROR] synthetic"]:
            self.assertRaises(ValueError, diagnostics, bad)
