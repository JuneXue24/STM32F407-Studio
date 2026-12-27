"""The NOR inspector reports occupancy, never simulated payloads or guessed partitions."""
import importlib.util
from pathlib import Path
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/inspect-smartlock-nor.py"
SPEC = importlib.util.spec_from_file_location("regions", SCRIPT)
NOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(NOR)


class NORRegions(unittest.TestCase):
    def test_geometry_and_boundaries(self):
        for power, model in enumerate(("W25Q16", "W25Q32", "W25Q64", "W25Q128"), 21):
            size = 1 << power
            raw = bytearray([255]) * size
            raw[-1] = 0
            text = NOR.report(raw, [f"{size-1}:1", "0:0x1000"])
            self.assertTrue(text.startswith(model + " "))
            self.assertIn("0x000000–0x000FFF\t4096\t0\t0\t0–0\t对齐\t未对照", text)
            self.assertIn(f"0x{size-1:06X}–0x{size-1:06X}\t1\t1\t1", text)
            self.assertIn("共享扇区", text)

    def test_partial_pages_compare_only_in_range(self):
        raw = bytearray([255]) * (2 << 20)
        before = bytes(raw)
        raw[254:258] = b"ABCD"
        text = NOR.report(raw, ["255:2"], before)
        self.assertIn("\t2\t2\t2\t0–0\t与区外共享扇区\t2", text)
        self.assertNotIn("ABCD", text)
        self.assertIn("\t4\t2\t0–511\t对齐\t未对照", NOR.report(raw, []))
        self.assertRaises(ValueError, NOR.report, raw, [], b"short")

    def test_refuse_invalid_regions_and_short_files(self):
        for specs in [["1:0"], ["0:20", "19:10"], ["0:257"], ["-1:1"], ["0x:1"], ["1:1:1"]]:
            self.assertRaises(ValueError, NOR.parse_regions, specs, 256)
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "small.bin"
            path.write_bytes(b"short")
            self.assertRaises(ValueError, NOR.read_image, path)
