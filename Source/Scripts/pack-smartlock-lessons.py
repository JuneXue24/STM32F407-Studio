#!/usr/bin/env python3
"""Package the eight offline SmartLock lessons. Never scan the working directory for inputs."""
import argparse
from io import BytesIO
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

REPO = Path(__file__).resolve().parents[2]
DOCS = REPO / "docs/smartlock"
APPS = REPO / "Source/Sources/LabCore/Resources"
PAGES = ("eeprom", "nor", "mg200", "cards", "startup", "schedule")
VIEWS = ("SmartLock-Keypad", "BoardViewerSmartLock")
SAMPLES = """<aside><strong>随包样例</strong>
<p>在 samples 目录选择合成输入。EEPROM 编辑器可打开 c02.bin 或 c04.bin，再查看双副本恢复。
W25Q 先载入 after.bin，再添加 before.bin。MG200 可导入 MG200-stale.csv 或 MG200-power.csv。</p></aside>"""


def assets():
    landing = (DOCS / "lessons.html").read_text(encoding="utf-8")
    landing = landing.replace("../../Source/Sources/LabCore/Resources/", "")
    yield "index.html", landing.replace("<!-- bundle-samples -->", SAMPLES).encode()
    for directory, stems in ((DOCS, PAGES), (APPS, VIEWS)):
        for stem in stems:
            filename = stem + ".html"
            yield filename, (directory / filename).read_bytes()
    for name in ("MG200-stale.csv", "MG200-power.csv"):
        yield "samples/" + name, (DOCS / name).read_bytes()
    # Fixed synthetic examples only. Do not read any .bin from disk.
    for model, size, offset in [("c02", 256, 0x40), ("c04", 512, 0x140)]:
        data = bytearray([255]) * size
        data[offset:offset+8] = bytes.fromhex("d1 25 80 07 12 34 56 78")
        yield f"samples/{model}.bin", bytes(data)
    data = bytearray([255]) * (2 << 20)
    data[4095] = 0
    data[4096] = 0x42
    yield "samples/before.bin", bytes(data)
    data[0], data[4095], data[-1] = 0x5a, 0xff, 0xc3
    yield "samples/after.bin", bytes(data)


def archive():
    output = BytesIO()
    with ZipFile(output, "w") as bundle:
        for name, contents in assets():
            # ZipInfo supplies a fixed timestamp. Do not embed paths or account metadata.
            entry = ZipInfo("SmartLock-Lab/" + name)
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            bundle.writestr(entry, contents, compress_type=ZIP_DEFLATED, compresslevel=9)
    return output.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.output.suffix.lower() != ".zip":
        parser.error("choose a new .zip file")
    data = archive()
    try:
        with args.output.open("xb") as stream:
            stream.write(data)
    except FileExistsError:
        parser.error("choose a new file, existing output left in place")
    print(f"SmartLock-Lab/index.html · 8 lessons · 6 synthetic samples · {len(data)} B")


if __name__ == "__main__":
    main()
