"""Portable checks for the synthetic mirror exercise, without a simulator."""
from pathlib import Path
import runpy
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/check-smartlock-mirror.py"
lesson = runpy.run_path(str(SCRIPT))
image, check = lesson["image"], lesson["check"]
A, B = lesson["EXAMPLE_A"], lesson["EXAMPLE_B"]


class MirrorTests(unittest.TestCase):
    def test_only_eight_bytes_per_page_may_change(self):
        for mode, size, first, second in [("c02", 256, 64, 72), ("c04", 512, 320, 336)]:
            original = image(mode, None, None)
            self.assertEqual(len(original), size)
            self.assertEqual(original[first:first+8], b"\xff"*8)
            self.assertEqual(original[second:second+8], b"\xff"*8)
            expected = bytearray(original)
            expected[first:first+8] = A
            expected[second:second+8] = B
            self.assertEqual(image(mode, A, B), expected)
            self.assertEqual([expected[i] for i in (0, first-1, second+8, -1)], [1, 2, 3, 4])
            self.assertRaises(ValueError, image, mode, A[:-1], B)

    def test_second_page_cut_requires_first_commit_and_no_uart_result(self):
        log = ("EEPROM · 合成 · 写入 1 次 · 写保护拦截 0\n"
               "USART1 TX 0 B · \nEEPROM 模拟掉电 · 7 ms · 写周期内，丢弃未完成页")
        check(log, None, 1, False)
        for bad in (log+log, log.replace("7 ms", "6 ms"), log.replace("写入 1", "写入 0"),
                    log.replace("0 B ·", "1 B · 31"), log.replace("未完成页", "页缓冲")):
            self.assertRaises(ValueError, check, bad, None, 1, False)

    def test_preservation_needs_positive_evidence(self):
        log = "EEPROM · 合成 · 写入 0 次 · 写保护拦截 0\nUSART1 TX 1 B · 38"
        check(log, 0x38, 0, False)
        for bad in (log.replace("38", "37"), log.replace("拦截 0", "拦截 1"),
                    log+"\n[WARNING] bad", log+"\n[ERROR] bad", log+"\n"+log, ""):
            self.assertRaises(ValueError, check, bad, 0x38, 0, False)
