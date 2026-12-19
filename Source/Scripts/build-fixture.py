#!/usr/bin/env python3
"""Assemble the position-resolved Thumb fixture and wrap its .text in an ARM ELF."""
import pathlib
import struct
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
destination = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / "Firmware" / "board-fixture.elf"
cpu = sys.argv[3] if len(sys.argv)>3 else "cortex-m4"
if cpu not in ("cortex-m3", "cortex-m4"):
    raise ValueError("Expected cortex-m3 or cortex-m4")
with tempfile.TemporaryDirectory(prefix="stm32-fixture-") as directory:
    intermediate = pathlib.Path(directory) / "fixture.o"
    subprocess.run(["xcrun", "clang", "--target=arm-none-eabi", "-mcpu=" + cpu, "-mthumb",
                    "-c", str(pathlib.Path(sys.argv[2]) if len(sys.argv)>2 else root / "Firmware" / "board-fixture.S"), "-o", str(intermediate)], check=True)
    obj = intermediate.read_bytes()

section_offset = struct.unpack_from("<I", obj, 32)[0]
header_size, section_count, names_index = struct.unpack_from("<HHH", obj, 46)

def section(index):
    return struct.unpack_from("<10I", obj, section_offset + index * header_size)

names_offset, names_size = section(names_index)[4:6]
names = obj[names_offset:names_offset + names_size]
sections = [section(i) for i in range(section_count)]
text = next(s for s in sections if names[s[0]:].split(b"\x00", 1)[0] == b".text")
assert not any(s[1] in (4, 9) and s[5] for s in sections), "Fixture must have no relocations"
payload = obj[text[4]:text[4] + text[5]]
base = 0x08000000
stack, entry = struct.unpack_from("<II", payload)
assert stack == (0x20005000 if cpu == "cortex-m3" else 0x20020000) and base <= (entry & ~1) < base + len(payload) and entry & 1
ident = b"\x7fELF\x01\x01\x01" + b"\x00" * 9
header = struct.pack("<16sHHIIIIIHHHHHH", ident, 2, 40, 1, entry, 52, 0, 0x05000000, 52, 32, 1, 0, 0, 0)
offset = 0x100
segment = struct.pack("<8I", 1, offset, base, base, len(payload), len(payload), 5, 0x100)
destination.parent.mkdir(parents=True, exist_ok=True)
destination.write_bytes((header + segment).ljust(offset, b"\x00") + payload)
print(destination)
