"""Decode the paused-CPU page-write stimulus. This is not a Renode run."""
from pathlib import Path
import runpy
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/check-smartlock-eeprom.py"
page_write = runpy.run_path(str(SCRIPT))["page_write"]


class PageBusTests(unittest.TestCase):
    def wire_bytes(self, commands):
        scl = sda = True
        active = False
        samples = []
        for row in commands:
            device, command, pin, level = row.split()
            self.assertEqual((device, command), ("sysbus.eeprom", "OnGPIO"))
            self.assertIn(level, ("true", "false"))
            high = level == "true"
            if pin == "0":
                if not scl and high and active:
                    samples.append(int(sda))
                scl = high
            else:
                self.assertEqual(pin, "1")
                if scl and sda != high:
                    self.assertEqual(active, high)
                    active = not high
                sda = high
        self.assertTrue(scl and sda and not active)
        self.assertEqual(samples.pop(), 0)  # rising SCL that prepares STOP
        self.assertEqual(len(samples) % 9, 0)
        result = []
        for i in range(0, len(samples), 9):
            self.assertEqual(samples[i+8], 1)  # master releases SDA for the slave ACK
            result.append(int("".join(map(str, samples[i:i+8])), 2))
        return result

    def test_device_address_selects_upper_bank(self):
        for address, device in [(0, 0xa0), (255, 0xa0), (256, 0xa2), (511, 0xa2)]:
            with self.subTest(address=address):
                self.assertEqual(self.wire_bytes(page_write(address, range(18))),
                                 [device, address % 256, *range(18)])

    def test_no_silent_wrap_of_invalid_start_address(self):
        for address in [-1, 512]:
            self.assertRaises(ValueError, page_write, address, [1, 2])
