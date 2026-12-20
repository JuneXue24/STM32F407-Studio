"""Build the v0.27.1 C stepping/breakpoint demo ELF with DWARF 4 line info and IRQ0 vector."""
import pathlib
import struct
import subprocess
import sys
import tempfile
from fixture_toolchain import clang_command

destination = pathlib.Path(sys.argv[1])
with tempfile.TemporaryDirectory() as work:
    obj = pathlib.Path(work) / "step-demo.o"
    subprocess.run(
        clang_command() + [
            "--target=arm-none-eabi", "-mcpu=cortex-m4", "-mthumb",
            "-gdwarf-4", "-ffreestanding", "-O0", "-c", "debug-step-demo.c", "-o", str(obj)
        ],
        cwd=pathlib.Path(__file__).resolve().parents[1] / "Firmware",
        check=True,
    )
    raw = obj.read_bytes()

off = struct.unpack_from("<I", raw, 32)[0]
size, count, names = struct.unpack_from("<HHH", raw, 46)
sections = [struct.unpack_from("<10I", raw, off + size * i) for i in range(count)]


def sec_data(s):
    return raw[s[4]:s[4] + s[5]]


shstr = sec_data(sections[names])
by_name = {shstr[s[0]:].split(b"\0", 1)[0]: s for s in sections}
base = 0x08000000
code = base + 512
text = bytearray(sec_data(by_name[b".text"]))
assert text

symtab_sec = by_name[b".symtab"]
strtab_sec = sections[symtab_sec[6]]
sym_bytes = sec_data(symtab_sec)
str_bytes = sec_data(strtab_sec)
sym_entries = [struct.unpack_from("<IIIBBH", sym_bytes, i) for i in range(0, len(sym_bytes), 16)]


def sym_name(entry):
    return str_bytes[entry[0]:].split(b"\0", 1)[0]


func_offsets = {}
for entry in sym_entries:
    if entry[5] < len(sections) and sections[entry[5]] == by_name[b".text"]:
        nm = sym_name(entry)
        if nm:
            func_offsets[nm] = entry[1] & ~1

assert b"reset" in func_offsets and b"irq0_handler" in func_offsets, f"missing handlers: {func_offsets}"

if b".rel.text" in by_name:
    calls = by_name[b".rel.text"]
    table = sec_data(sections[calls[6]])
    for pos, info in struct.iter_unpack("<II", sec_data(calls)):
        rtype = info & 255
        sym = struct.unpack_from("<IIIBBH", table, (info >> 8) * 16)
        assert rtype == 10 and sections[sym[5]] == by_name[b".text"], f"unexpected reloc {rtype}"
        assert struct.unpack_from("<HH", text, pos) == (0xF7FF, 0xFFFE)
        delta = (sym[1] & ~1) - pos - 4
        assert -4096 <= delta < 4096 and delta % 2 == 0
        s_bit = 1 if delta < 0 else 0
        imm10 = (delta >> 12) & 0x3FF
        imm11 = (delta >> 1) & 0x7FF
        i1 = (~((delta >> 23) & 1) ^ s_bit) & 1
        i2 = (~((delta >> 22) & 1) ^ s_bit) & 1
        hw1 = 0xF000 | (s_bit << 10) | imm10
        hw2 = 0xD000 | (i1 << 13) | (i2 << 11) | imm11
        struct.pack_into("<HH", text, pos, hw1, hw2)

lines = bytearray(sec_data(by_name[b".debug_line"]))
if b".rel.debug_line" in by_name:
    rel = by_name[b".rel.debug_line"]
    symbols = sec_data(sections[rel[6]])
    for pos, info in struct.iter_unpack("<II", sec_data(rel)):
        assert (info & 255) == 2
        sym = struct.unpack_from("<IIIBBH", symbols, (info >> 8) * 16)
        assert sections[sym[5]] == by_name[b".text"]
        addend = struct.unpack_from("<I", lines, pos)[0]
        struct.pack_into("<I", lines, pos, code + (sym[1] & ~1) + addend)

reset_vec = (code + func_offsets[b"reset"]) | 1
irq0_vec = (code + func_offsets[b"irq0_handler"]) | 1
# Cortex-M4 向量表：0=MSP, 1=Reset, ..., 16=IRQ0
vectors = [0] * 128
vectors[0] = 0x20020000
vectors[1] = reset_vec
vectors[16] = irq0_vec
payload = struct.pack("<128I", *vectors) + text

shnames = b"\0.text\0.debug_line\0.shstrtab\0.bss\0.strtab\0.symtab\0"
strings = b"\0loop_counter\0accum_sum\0fact_result\0irq_count\0"
symbols_out = bytes(16)
for i, name in enumerate([b"loop_counter", b"accum_sum", b"fact_result", b"irq_count"]):
    symbols_out += struct.pack("<IIIBBH", strings.index(name), 0x20000000 + 4 * i, 4, 0x11, 0, 4)

start = 0x100
lineoff = start + len(payload)
nameoff = lineoff + len(lines)
stroff = nameoff + len(shnames)
symoff = (stroff + len(strings) + 3) & ~3
shoff = symoff + len(symbols_out)
header = struct.pack(
    "<16sHHIIIIIHHHHHH",
    b"\x7fELF\x01\x01\x01", 2, 40, 1, reset_vec, 52, shoff,
    0x05000000, 52, 32, 1, 40, 7, 3,
)
segment = struct.pack("<8I", 1, start, base, base, len(payload), len(payload), 5, 256)
out = ((header + segment).ljust(start, b"\0") + payload + lines + shnames + strings).ljust(symoff, b"\0") + symbols_out + bytes(40)
for name, kind, flags, addr, offset, length in [
    (b".text", 1, 6, base, start, len(payload)),
    (b".debug_line", 1, 0, 0, lineoff, len(lines)),
    (b".shstrtab", 3, 0, 0, nameoff, len(shnames)),
    (b".bss", 8, 3, 0x20000000, 0, 16),
    (b".strtab", 3, 0, 0, stroff, len(strings)),
]:
    out += struct.pack("<10I", shnames.index(name), kind, flags, addr, offset, length, 0, 0, 1, 0)
out += struct.pack("<10I", shnames.index(b".symtab"), 2, 0, 0, symoff, len(symbols_out), 5, 1, 4, 16)
destination.write_bytes(out)
