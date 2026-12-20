"""Build a freestanding Thumb demo and retain clang's DWARF 4 line program."""
import pathlib
import struct
import subprocess
import sys
import tempfile
from fixture_toolchain import clang_command

destination = pathlib.Path(sys.argv[1])
with tempfile.TemporaryDirectory() as work:
    obj = pathlib.Path(work) / "demo.o"
    subprocess.run(clang_command() + ["--target=arm-none-eabi", "-mcpu=cortex-m4", "-mthumb",
                    "-gdwarf-4", "-ffreestanding", "-O1", "-c", "debug-demo.c", "-o", str(obj)],
                   cwd=pathlib.Path(__file__).resolve().parents[1] / "Firmware", check=True)
    raw = obj.read_bytes()

off = struct.unpack_from("<I", raw, 32)[0]
size, count, names = struct.unpack_from("<HHH", raw, 46)
sections = [struct.unpack_from("<10I", raw, off + size*i) for i in range(count)]
def data(s):
    return raw[s[4]:s[4]+s[5]]
strings = data(sections[names])
by_name = {strings[s[0]:].split(b"\0", 1)[0]: s for s in sections}
base = 0x08000000
code = base + 512
text = bytearray(data(by_name[b".text"]))
assert text
# Some clang versions leave a local R_ARM_THM_CALL relocation for add_five.
if b".rel.text" in by_name:
    calls = by_name[b".rel.text"]
    table = data(sections[calls[6]])
    for pos, info in struct.iter_unpack("<II", data(calls)):
        sym = struct.unpack_from("<IIIBBH", table, (info >> 8)*16)
        assert info & 255 == 10 and sections[sym[5]] == by_name[b".text"]
        assert struct.unpack_from("<HH", text, pos) == (0xf7ff, 0xfffe)  # implicit addend -4
        delta = (sym[1] & ~1) - pos - 4
        assert -4096 <= delta < 4096 and delta % 2 == 0
        struct.pack_into("<HH", text, pos, 0xf7ff if delta < 0 else 0xf000, 0xf800 | ((delta >> 1) & 2047))
lines = bytearray(data(by_name[b".debug_line"]))
rel = by_name[b".rel.debug_line"]
symbols = data(sections[rel[6]])
for pos, info in struct.iter_unpack("<II", data(rel)):
    assert info & 255 == 2
    sym = struct.unpack_from("<IIIBBH", symbols, (info >> 8)*16)
    assert sections[sym[5]] == by_name[b".text"]
    addend = struct.unpack_from("<I", lines, pos)[0]
    struct.pack_into("<I", lines, pos, code + sym[1] + addend)

payload = struct.pack("<II", 0x20020000, code + 1).ljust(512, b"\0") + text
# Link named 32-bit aliases for the C demo's three fixed RAM words.
names = b"\0.text\0.debug_line\0.shstrtab\0.bss\0.strtab\0.symtab\0"
strings = b"\0input_value\0sum\0doubled\0"
symbols = bytes(16)
for i, name in enumerate([b"input_value", b"sum", b"doubled"]):
    symbols += struct.pack("<IIIBBH", strings.index(name), 0x20000000 + 4*i, 4, 0x11, 0, 4)
start = 0x100
lineoff = start + len(payload)
nameoff = lineoff + len(lines)
stroff = nameoff + len(names)
symoff = (stroff + len(strings) + 3) & ~3
shoff = symoff + len(symbols)
header = struct.pack("<16sHHIIIIIHHHHHH", b"\x7fELF\x01\x01\x01", 2, 40, 1, code+1, 52, shoff,
                     0x05000000, 52, 32, 1, 40, 7, 3)
segment = struct.pack("<8I", 1, start, base, base, len(payload), len(payload), 5, 256)
out = ((header+segment).ljust(start,b"\0") + payload + lines + names + strings).ljust(symoff,b"\0") + symbols + bytes(40)
for name, kind, flags, addr, offset, length in [
    (b".text",1,6,base,start,len(payload)), (b".debug_line",1,0,0,lineoff,len(lines)),
    (b".shstrtab",3,0,0,nameoff,len(names)), (b".bss",8,3,0x20000000,0,12),
    (b".strtab",3,0,0,stroff,len(strings))]:
    out += struct.pack("<10I", names.index(name), kind, flags, addr, offset, length, 0, 0, 1, 0)
out += struct.pack("<10I", names.index(b".symtab"), 2, 0, 0, symoff, len(symbols), 5, 1, 4, 16)
destination.write_bytes(out)
