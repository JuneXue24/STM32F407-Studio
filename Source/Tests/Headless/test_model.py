"""完整生成默认板 GLB，并独立检查容器、网格及离线资源契约。"""
import base64
import io
import json
import math
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

SOURCE = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(SOURCE / "Model"))
import printing


def embedded(html):
    match = re.search(r'<script id="glb" type="application/octet-stream">([^<]+)</script>', html)
    if not match:
        raise ValueError("离线页面缺少内嵌 GLB")
    return base64.b64decode(match.group(1).strip(), validate=True)


def decode_glb(raw):
    if struct.unpack_from("<4sII", raw) != (b"glTF", 2, len(raw)):
        raise ValueError("GLB 头部不一致")
    size, kind = struct.unpack_from("<I4s", raw, 12)
    if kind != b"JSON" or size % 4:
        raise ValueError("GLB JSON 块不合法")
    doc = json.loads(raw[20:20 + size])
    bin_size, kind = struct.unpack_from("<I4s", raw, 20 + size)
    binary = raw[28 + size:]
    if kind != b"BIN\0" or bin_size != len(binary) or bin_size % 4:
        raise ValueError("GLB BIN 块不合法")
    return doc, binary


def view_bytes(doc, binary, index):
    view = doc["bufferViews"][index]
    start = view.get("byteOffset", 0)
    return binary[start:start + view["byteLength"]]


class ModelTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory(prefix="studio-model-test-")
        cls.addClassCleanup(cls.directory.cleanup)
        cls.work = Path(cls.directory.name)
        subprocess.run([sys.executable, str(SOURCE / "Model/build.py"), str(cls.work)], check=True)
        cls.raw = (cls.work / "STM32F407-V3.2.1.glb").read_bytes()
        cls.doc, cls.binary = decode_glb(cls.raw)

    def test_offline_viewer_embeds_exact_model(self):
        html = (self.work / "BoardViewer.html").read_text()
        self.assertNotIn("__BOARD_DATA__", html)
        self.assertEqual(embedded(html), self.raw)
        self.assertNotRegex(html, r'<script[^>]+src=["\']https?://')
        self.assertIn("V3.2.1", html)

    def test_repeat_generation_is_identical(self):
        second = self.work / "repeat"
        subprocess.run([sys.executable, str(SOURCE / "Model/build.py"), str(second)], check=True)
        self.assertEqual((second / "STM32F407-V3.2.1.glb").read_bytes(), self.raw)
        self.assertEqual((second / "BoardViewer.html").read_bytes(), (self.work / "BoardViewer.html").read_bytes())

    def test_geometry_matches_existing_default_board(self):
        old, binary = decode_glb(embedded((SOURCE / "Sources/LabCore/Resources/BoardViewer.html").read_text()))
        # 字体可改变纹理 PNG；节点、交互标记和所有网格字节必须维持默认板卡。
        for key in ("nodes", "meshes", "scenes", "accessors"):
            self.assertEqual(self.doc[key], old[key], key)
        for accessor in self.doc["accessors"]:
            index = accessor["bufferView"]
            self.assertEqual(view_bytes(self.doc, self.binary, index), view_bytes(old, binary, index))
        leds = sorted(n["extras"]["led"] for n in self.doc["nodes"] if "led" in n.get("extras", {}))
        keys = sorted(n["extras"]["key"] for n in self.doc["nodes"] if "key" in n.get("extras", {}))
        self.assertEqual(leds, [0, 1, 2, 3])
        self.assertEqual(keys, [1, 2, 3, 4, 5])

    def test_buffer_accessors_and_triangles(self):
        doc, binary = self.doc, self.binary
        length = doc["buffers"][0]["byteLength"]
        self.assertTrue(0 <= len(binary) - length <= 3)
        for view in doc["bufferViews"]:
            self.assertEqual(view["buffer"], 0)
            self.assertEqual(view.get("byteOffset", 0) % 4, 0)
            self.assertLessEqual(view.get("byteOffset", 0) + view["byteLength"], length)
        arrays = []
        for accessor in doc["accessors"]:
            count = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[accessor["type"]]
            fmt = {5126: "f", 5123: "H", 5125: "I"}[accessor["componentType"]]
            raw = view_bytes(doc, binary, accessor["bufferView"])
            self.assertEqual(len(raw), accessor["count"] * count * struct.calcsize(fmt))
            values = list(struct.iter_unpack("<" + fmt * count, raw))
            self.assertTrue(all(math.isfinite(v) for row in values for v in row))
            if "min" in accessor:
                for axis in range(count):
                    self.assertAlmostEqual(min(v[axis] for v in values), accessor["min"][axis], places=7)
                    self.assertAlmostEqual(max(v[axis] for v in values), accessor["max"][axis], places=7)
            arrays.append(values)
        triangles = 0
        for mesh in doc["meshes"]:
            for primitive in mesh["primitives"]:
                vertices = arrays[primitive["attributes"]["POSITION"]]
                normals = arrays[primitive["attributes"]["NORMAL"]]
                indices = arrays[primitive["indices"]]
                self.assertEqual(len(normals), len(vertices))
                self.assertEqual(len(indices) % 3, 0)
                self.assertTrue(all(0 <= i[0] < len(vertices) for i in indices))
                for normal in normals:
                    self.assertAlmostEqual(sum(v * v for v in normal), 1, places=5)
                # 反射 Y 轴后需同步反转三角形绕序，防止背面剔除使表面消失。
                for i in range(0, len(indices), 3):
                    a, b, c = [vertices[indices[i + j][0]] for j in range(3)]
                    u, v = [b[k] - a[k] for k in range(3)], [c[k] - a[k] for k in range(3)]
                    cross = (u[1]*v[2]-u[2]*v[1], u[2]*v[0]-u[0]*v[2], u[0]*v[1]-u[1]*v[0])
                    normal = normals[indices[i][0]]
                    self.assertGreaterEqual(sum(cross[k] * normal[k] for k in range(3)), -1e-12)
                triangles += len(indices) // 3
        self.assertGreater(triangles, 1000)
        print(f"默认板模型：{len(doc['nodes'])} 节点，{triangles} 三角形，{len(self.raw)} 字节", flush=True)

    def test_embedded_textures_are_readable_png(self):
        self.assertEqual(len(self.doc["images"]), 3)
        for image in self.doc["images"]:
            self.assertEqual(image["mimeType"], "image/png")
            with Image.open(io.BytesIO(view_bytes(self.doc, self.binary, image["bufferView"]))) as png:
                self.assertEqual(png.format, "PNG")
                png.verify()


class FontTests(unittest.TestCase):
    def tearDown(self):
        printing.font_path.cache_clear()
        printing.pixel_font.cache_clear()
        printing.font.cache_clear()

    def test_missing_explicit_font_has_actionable_error(self):
        with patch.dict(os.environ, {"STUDIO_FONT_CN": "/nonexistent/studio-font.ttf"}):
            printing.font_path.cache_clear()
            with self.assertRaisesRegex(FileNotFoundError, "STUDIO_FONT_CN"):
                printing.font(2, "cn")

    def test_explicit_font_path_with_spaces(self):
        source = printing.font_path("bold")
        with tempfile.TemporaryDirectory(prefix="font path ") as d:
            target = Path(d) / "bold font.ttf"
            target.write_bytes(source.read_bytes())
            with patch.dict(os.environ, {"STUDIO_FONT_BOLD": str(target)}):
                printing.font_path.cache_clear()
                self.assertEqual(printing.font_path("bold"), target)
                self.assertGreater(printing.pixel_font(20, "bold").getlength("STM32"), 0)


class F103ModelTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory(prefix="studio-f103-model-test-")
        cls.addClassCleanup(cls.directory.cleanup)
        cls.work = Path(cls.directory.name)
        subprocess.run([sys.executable, str(SOURCE / "Model/build_f103.py"), str(cls.work)], check=True)
        cls.raw = (cls.work / "STM32F103C8T6-BluePill.glb").read_bytes()
        cls.doc, cls.binary = decode_glb(cls.raw)

    def test_f103_offline_viewer_and_approximate_notice(self):
        html = (self.work / "BoardViewerF103.html").read_text()
        self.assertNotIn("__BOARD_DATA__", html)
        self.assertEqual(embedded(html), self.raw)
        self.assertNotRegex(html, r'<script[^>]+src=["\']https?://')
        self.assertIn("STM32F103C8T6", html)
        self.assertIn("近似", html)
        self.assertIn("Approximate", self.doc["asset"]["extras"]["dimensions"])

    def test_f103_repeat_generation_and_committed_geometry(self):
        second = self.work / "repeat"
        subprocess.run([sys.executable, str(SOURCE / "Model/build_f103.py"), str(second)], check=True)
        self.assertEqual((second / "STM32F103C8T6-BluePill.glb").read_bytes(), self.raw)
        self.assertEqual((second / "BoardViewerF103.html").read_bytes(), (self.work / "BoardViewerF103.html").read_bytes())

        committed_path = SOURCE / "Sources/LabCore/Resources/BoardViewerF103.html"
        self.assertTrue(committed_path.is_file(), "缺少已提交的 BoardViewerF103.html")
        old, binary = decode_glb(embedded(committed_path.read_text()))
        for key in ("nodes", "meshes", "scenes", "accessors"):
            self.assertEqual(self.doc[key], old[key], key)
        for accessor in self.doc["accessors"]:
            index = accessor["bufferView"]
            self.assertEqual(view_bytes(self.doc, self.binary, index), view_bytes(old, binary, index))

    def test_f103_nodes_interactive_extras_and_headers(self):
        names = {n["name"] for n in self.doc["nodes"]}
        for required in (
            "PCB", "U1 · STM32F103C8T6", "J1 · GPIO Left", "J2 · GPIO Right",
            "SWD · Debug", "USB · Micro-USB", "BOOT jumpers", "K1 · RESET",
            "PC13 · LED", "L6 · Power", "Crystals and passives",
        ):
            self.assertIn(required, names)
        leds = sorted(n["extras"]["led"] for n in self.doc["nodes"] if "led" in n.get("extras", {}))
        keys = sorted(n["extras"]["key"] for n in self.doc["nodes"] if "key" in n.get("extras", {}))
        self.assertEqual(leds, [0])
        self.assertEqual(keys, [5])

        import build_f103
        self.assertEqual(len(build_f103.J1_PINS), 20)
        self.assertEqual(len(build_f103.J2_PINS), 20)
        self.assertEqual(len(build_f103.SWD_PINS), 4)
        all_pins = build_f103.J1_PINS + build_f103.J2_PINS + build_f103.SWD_PINS
        gpios = [p for p in all_pins if re.fullmatch(r"P[ABC]\d+", p)]
        self.assertEqual(len(gpios), len(set(gpios)), "F103 排针存在重复 GPIO 绑定")
        self.assertEqual(all_pins.count("GND"), 4)
        self.assertEqual(all_pins.count("3V3"), 3)
        self.assertEqual(all_pins.count("5V"), 1)

    def test_f103_buffer_accessors_winding_and_textures(self):
        doc, binary = self.doc, self.binary
        length = doc["buffers"][0]["byteLength"]
        self.assertTrue(0 <= len(binary) - length <= 3)
        arrays = []
        for accessor in doc["accessors"]:
            count = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[accessor["type"]]
            fmt = {5126: "f", 5123: "H", 5125: "I"}[accessor["componentType"]]
            raw = view_bytes(doc, binary, accessor["bufferView"])
            self.assertEqual(len(raw), accessor["count"] * count * struct.calcsize(fmt))
            values = list(struct.iter_unpack("<" + fmt * count, raw))
            self.assertTrue(all(math.isfinite(v) for row in values for v in row))
            arrays.append(values)
        triangles = 0
        for mesh in doc["meshes"]:
            for primitive in mesh["primitives"]:
                vertices = arrays[primitive["attributes"]["POSITION"]]
                normals = arrays[primitive["attributes"]["NORMAL"]]
                indices = arrays[primitive["indices"]]
                self.assertEqual(len(normals), len(vertices))
                self.assertEqual(len(indices) % 3, 0)
                for normal in normals:
                    self.assertAlmostEqual(sum(v * v for v in normal), 1, places=5)
                for i in range(0, len(indices), 3):
                    a, b, c = [vertices[indices[i + j][0]] for j in range(3)]
                    u, v = [b[k] - a[k] for k in range(3)], [c[k] - a[k] for k in range(3)]
                    cross = (u[1]*v[2]-u[2]*v[1], u[2]*v[0]-u[0]*v[2], u[0]*v[1]-u[1]*v[0])
                    normal = normals[indices[i][0]]
                    self.assertGreaterEqual(sum(cross[k] * normal[k] for k in range(3)), -1e-12)
                triangles += len(indices) // 3
        self.assertGreater(triangles, 1000)
        self.assertEqual(len(doc["images"]), 3)
        for image in doc["images"]:
            self.assertEqual(image["mimeType"], "image/png")
            with Image.open(io.BytesIO(view_bytes(doc, binary, image["bufferView"]))) as png:
                self.assertEqual(png.format, "PNG")
                png.verify()
        print(f"F103 最小系统板模型：{len(doc['nodes'])} 节点，{triangles} 三角形，{len(self.raw)} 字节", flush=True)


if __name__ == "__main__":
    unittest.main()
