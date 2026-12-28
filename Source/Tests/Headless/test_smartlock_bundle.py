"""Check the portable lesson bundle, separate from published application archives."""
from html.parser import HTMLParser
from io import BytesIO
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[3]
SCRIPT = ROOT / "Source/Scripts/pack-smartlock-lessons.py"
BUILD = runpy.run_path(str(SCRIPT))["archive"]
PREFIX = "SmartLock-Lab/"


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.targets = []

    def handle_starttag(self, tag, attrs):
        if tag == "a":
            self.targets.append(dict(attrs)["href"])


class LessonTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.payload = BUILD()

    def test_local_links_and_exact_inputs(self):
        original = ROOT / "docs/smartlock/lessons.html"
        landing = Links()
        landing.feed(original.read_text(encoding="utf-8"))
        self.assertEqual(len(landing.targets), 8)
        with ZipFile(BytesIO(self.payload)) as bundle:
            self.assertIsNone(bundle.testzip())
            packed = Links()
            packed.feed(bundle.read(PREFIX+"index.html").decode())
            self.assertEqual(packed.targets, [Path(t).name for t in landing.targets])
            for source, target in zip(landing.targets, packed.targets):
                path = (original.parent / source).resolve()
                self.assertTrue(path.is_relative_to(ROOT))
                self.assertEqual(bundle.read(PREFIX+target), path.read_bytes())
            files = {"index.html", *packed.targets}
            files.update("samples/"+sample for sample in ("MG200-stale.csv", "MG200-power.csv",
                                                         "before.bin", "after.bin", "c02.bin", "c04.bin"))
            self.assertEqual(len(files), 15)
            self.assertCountEqual(bundle.namelist(), [PREFIX+name for name in files])

    def test_synthetic_data(self):
        with ZipFile(BytesIO(self.payload)) as bundle:
            for mode, size, at in [("c02", 256, 64), ("c04", 512, 320)]:
                data = bundle.read(PREFIX+"samples/"+mode+".bin")
                self.assertEqual(len(data), size)
                self.assertEqual(data[at:at+8], bytes.fromhex("D1 25 80 07 12 34 56 78"))
                self.assertEqual(data.count(255), size-8)
            before, after = (bundle.read(PREFIX+"samples/"+stage+".bin") for stage in ["before", "after"])
            self.assertEqual(len(before), 2 << 20)
            self.assertEqual(len(after), len(before))
            self.assertEqual([i for i, (a, b) in enumerate(zip(before, after)) if a != b],
                             [0, 4095, len(after)-1])

    def test_reproducible_and_no_overwrite(self):
        self.assertEqual(self.payload, BUILD())
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/"existing.zip"
            path.write_bytes(b"keep")
            result = subprocess.run([sys.executable, "-B", SCRIPT, path], capture_output=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn(b"existing output left in place", result.stderr)
            self.assertEqual(path.read_bytes(), b"keep")
