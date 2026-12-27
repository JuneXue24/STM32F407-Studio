"""Validate synthetic synchronization records. Does not run FreeRTOS."""
from pathlib import Path
import runpy
import struct
import unittest


check = runpy.run_path(str(Path(__file__).resolve().parents[2] / "Scripts/check-smartlock-sync.py"))["check"]
RECORDS = [
    (1, 2, 3, 1, 0, 0), (2, 1, 1, 2, 0, 0), (3, 2, 3, 1, 0, 42), (4, 1, 3, 2, 0, 0),
    (5, 2, 3, 1, 2, 0), (6, 1, 1, 2, 2, 0), (7, 2, 3, 1, 2, 4), (8, 1, 1, 2, 2, 0),
    (9, 2, 3, 1, 2, 0), (10, 1, 1, 2, 2, 0), (11, 2, 3, 3, 7, 5),
]
DATA = b"".join(struct.pack("<BBBBHB", *row) for row in RECORDS)


def log(data):
    return f"""PASS 两份固件的 Flash 镜像一致
1000 ms · PC 0x08000132 · HCLK 84000 kHz · PA0 0 · PC4 0 · SysTick LOAD 16799 · 异常号 0
USART1 TX {len(data)} B · {data.hex(' ')}
USART6 TX 0 B ·
"""


class SyncTests(unittest.TestCase):
    def test_priority_and_timeout(self):
        rows = check(log(DATA))
        self.assertEqual([rows[i][3] for i in [1, 3, 5]], [1, 3, 1])
        self.assertEqual(rows[-1], (11, 7, "Consume", 3, "suspended", "receive_timeout", 5))

    def test_invalid_event_id_task_priority_peer_or_payload(self):
        for i in range(len(RECORDS)):
            for offset in [0, 1, 2, 3, 6]:
                data = bytearray(DATA)
                data[7*i + offset] ^= 1
                self.assertRaises(ValueError, check, log(data))

    def test_short_wait_incomplete_or_unreliable_capture(self):
        for index, tick in [(4, 1), (10, 6), (7, 1)]:
            data = bytearray(DATA)
            data[index*7 + 4] = tick
            self.assertRaises(ValueError, check, log(data))
        valid = log(DATA)
        for bad in [valid+valid, valid+"[WARNING] unexpected", valid.replace("84000", "16000"),
                    valid.replace("异常号 0", "异常号 3"), log(DATA[:-1]), valid.replace("77 B", "78 B"),
                    valid.replace("PASS", "FAIL"), valid.replace("01 02", "01 zz")]:
            self.assertRaises(ValueError, check, bad)
