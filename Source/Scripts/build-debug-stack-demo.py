"""Build the v0.27.3 C call-stack & disassembly demo ELF with DWARF 4 info, PendSV/IRQ0 vectors, and a no-source mixed-width Thumb-2 stub."""
import pathlib
import struct
import subprocess
import sys
import tempfile
from fixture_toolchain import clang_command

destination = pathlib.Path(sys.argv[1])
with tempfile.TemporaryDirectory() as work:
    obj = pathlib.Path(work) / "stack-demo.o"
    subprocess.run(
        clang_command() + [
            "--target=arm-none-eabi", "-mcpu=cortex-m4", "-mthumb",
            "-gdwarf-4", "-ffreestanding", "-fno-common", "-O0",
            "-c", "debug-stack-demo.c", "-o", str(obj),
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
sec_names = [shstr[s[0]:].split(b"\0", 1)[0] for s in sections]
by_name = {nm: (idx, sections[idx]) for idx, nm in enumerate(sec_names)}

flash_base = 0x08000000
code_base = flash_base + 512
sram_base = 0x20000000

text_idx, text_sec = by_name[b".text"]
bss_idx, bss_sec = by_name[b".bss"]
text = bytearray(sec_data(text_sec))
assert text

# Pad .text to 4-byte boundary and append a no-source mixed-width (16-bit + 32-bit Thumb-2) stub:
#   +0x00: BF00       nop                  (16-bit)
#   +0x02: F241 2134  movw r1, #0x1234     (32-bit)
#   +0x06: F2C0 0101  movt r1, #0x0001     (32-bit) -> r1 = 0x00011234
#   +0x0A: 3005       adds r0, #5          (16-bit)
#   +0x0C: EB00 0001  add.w r0, r0, r1     (32-bit)
#   +0x10: 4770       bx lr                (16-bit)
#   +0x12: BF00       nop                  (16-bit)
while len(text) % 4 != 0:
    text.extend(b"\x00\xBF")  # nop
nosource_offset = len(text)
nosource_stub = struct.pack(
    "<10H",
    0xBF00,
    0xF241, 0x2134,
    0xF2C0, 0x0101,
    0x3005,
    0xEB00, 0x0001,
    0x4770,
    0xBF00,
)
text.extend(nosource_stub)

symtab_idx, symtab_sec = by_name[b".symtab"]
strtab_sec = sections[symtab_sec[6]]
sym_bytes = sec_data(symtab_sec)
str_bytes = sec_data(strtab_sec)
sym_entries = [struct.unpack_from("<IIIBBH", sym_bytes, i) for i in range(0, len(sym_bytes), 16)]


def sym_name(entry):
    return str_bytes[entry[0]:].split(b"\0", 1)[0]


def sym_vaddr(entry):
    nm = sym_name(entry)
    if nm == b"mixed_nosource_entry":
        return code_base + nosource_offset
    shndx = entry[5]
    if shndx == text_idx:
        return code_base + entry[1]
    if shndx == bss_idx:
        return sram_base + entry[1]
    return entry[1]


func_offsets = {}
func_symbols = []
bss_globals = []
for entry in sym_entries:
    nm = sym_name(entry)
    if not nm:
        continue
    if entry[5] == text_idx and (entry[3] & 0xF) == 2:  # STT_FUNC
        func_offsets[nm] = entry[1] & ~1
        func_symbols.append((nm, (code_base + (entry[1] & ~1)) | 1, entry[2], entry[3]))
    elif entry[5] == bss_idx and (entry[3] >> 4) >= 1 and entry[2] > 0:
        bss_globals.append((nm, sram_base + entry[1], entry[2], entry[3]))

# Deliberately omit mixed_nosource_entry from .debug_line, but keep its function symbol optional/visible in .symtab
func_symbols.append((b"mixed_nosource_entry", (code_base + nosource_offset) | 1, len(nosource_stub), (1 << 4) | 2))

for required in [b"reset", b"irq0_handler", b"pendsv_handler", b"level1_top", b"level2_mid", b"level3_leaf", b"recurse_sum"]:
    assert required in func_offsets, f"missing {required}: {func_offsets}"


def patch_movw_movt(buf, pos, target, is_movt):
    hw1, hw2 = struct.unpack_from("<HH", buf, pos)
    imm4 = hw1 & 0xF
    i_bit = (hw1 >> 10) & 1
    imm3 = (hw2 >> 12) & 0x7
    imm8 = hw2 & 0xFF
    addend = (imm4 << 12) | (i_bit << 11) | (imm3 << 8) | imm8
    if addend >= 0x8000:
        addend -= 0x10000
    val = (target + addend) & 0xFFFFFFFF
    imm16 = (val >> 16) if is_movt else (val & 0xFFFF)
    new_hw1 = (hw1 & 0xFBF0) | (((imm16 >> 11) & 1) << 10) | ((imm16 >> 12) & 0xF)
    new_hw2 = (hw2 & 0x8F00) | (((imm16 >> 8) & 0x7) << 12) | (imm16 & 0xFF)
    struct.pack_into("<HH", buf, pos, new_hw1, new_hw2)


if b".rel.text" in by_name:
    _, rel_text = by_name[b".rel.text"]
    for pos, info in struct.iter_unpack("<II", sec_data(rel_text)):
        rtype = info & 255
        sym = sym_entries[info >> 8]
        if rtype == 10:  # R_ARM_THM_CALL
            target_off = nosource_offset if sym_name(sym) == b"mixed_nosource_entry" else (sym[1] & ~1)
            delta = target_off - pos - 4
            assert -16384 <= delta < 16384 and delta % 2 == 0
            s_bit = 1 if delta < 0 else 0
            imm10 = (delta >> 12) & 0x3FF
            imm11 = (delta >> 1) & 0x7FF
            i1 = (~((delta >> 23) & 1) ^ s_bit) & 1
            i2 = (~((delta >> 22) & 1) ^ s_bit) & 1
            hw1 = 0xF000 | (s_bit << 10) | imm10
            hw2 = 0xD000 | (i1 << 13) | (i2 << 11) | imm11
            struct.pack_into("<HH", text, pos, hw1, hw2)
        elif rtype == 2:  # R_ARM_ABS32
            addend = struct.unpack_from("<I", text, pos)[0]
            struct.pack_into("<I", text, pos, (sym_vaddr(sym) + addend) & 0xFFFFFFFF)
        elif rtype == 47:  # R_ARM_THM_MOVW_ABS_NC
            patch_movw_movt(text, pos, sym_vaddr(sym), False)
        elif rtype == 48:  # R_ARM_THM_MOVT_ABS
            patch_movw_movt(text, pos, sym_vaddr(sym), True)
        else:
            raise AssertionError(f"unsupported .text relocation type {rtype}")


def relocate_debug_section(sec_key):
    _, sec = by_name[sec_key]
    buf = bytearray(sec_data(sec))
    rel_key = b".rel" + sec_key
    if rel_key in by_name:
        _, rel_sec = by_name[rel_key]
        for pos, info in struct.iter_unpack("<II", sec_data(rel_sec)):
            rtype = info & 255
            assert rtype == 2, f"unexpected debug reloc {rtype} in {rel_key}"
            sym = sym_entries[info >> 8]
            addend = struct.unpack_from("<I", buf, pos)[0]
            if sym[5] == text_idx:
                val = code_base + (sym[1] & ~1) + addend
            elif sym[5] == bss_idx:
                val = sram_base + sym[1] + addend
            else:
                val = sym[1] + addend
            struct.pack_into("<I", buf, pos, val & 0xFFFFFFFF)
    return bytes(buf)


debug_line = relocate_debug_section(b".debug_line")
debug_info = relocate_debug_section(b".debug_info")
debug_abbrev = sec_data(by_name[b".debug_abbrev"][1])
debug_str = sec_data(by_name[b".debug_str"][1])

reset_vec = (code_base + func_offsets[b"reset"]) | 1
pendsv_vec = (code_base + func_offsets[b"pendsv_handler"]) | 1
irq0_vec = (code_base + func_offsets[b"irq0_handler"]) | 1
vectors = [0] * 128
vectors[0] = 0x20020000
vectors[1] = reset_vec
vectors[14] = pendsv_vec  # PendSV (exception #14)
vectors[16] = irq0_vec    # IRQ0   (exception #16)
payload = struct.pack("<128I", *vectors) + bytes(text)

# Build output .shstrtab, .strtab, .symtab (include both functions in .text and globals in .bss)
shnames = b"\0.text\0.bss\0.debug_line\0.debug_info\0.debug_abbrev\0.debug_str\0.shstrtab\0.strtab\0.symtab\0"
strings = bytearray(b"\0")
symbols_out = bytearray(16)  # STN_UNDEF
# Local symbols first, then global symbols (ELF convention: sh_info = first non-local symbol index)
local_syms = []
global_syms = []
for nm, addr, sz, st_info in sorted(func_symbols, key=lambda x: x[1]):
    entry = (nm, addr, sz, st_info, 1)  # shndx 1 = .text
    if (st_info >> 4) == 0:
        local_syms.append(entry)
    else:
        global_syms.append(entry)
for nm, addr, sz, st_info in sorted(bss_globals, key=lambda x: x[1]):
    entry = (nm, addr, sz, st_info, 2)  # shndx 2 = .bss
    if (st_info >> 4) == 0:
        local_syms.append(entry)
    else:
        global_syms.append(entry)

first_global_index = 1 + len(local_syms)
for nm, addr, sz, st_info, shndx in local_syms + global_syms:
    name_idx = len(strings)
    strings.extend(nm + b"\0")
    symbols_out.extend(struct.pack("<IIIBBH", name_idx, addr, sz, st_info, 0, shndx))

start = 0x100
line_off = start + len(payload)
info_off = line_off + len(debug_line)
abbrev_off = info_off + len(debug_info)
dstr_off = abbrev_off + len(debug_abbrev)
shstr_off = dstr_off + len(debug_str)
strtab_off = shstr_off + len(shnames)
symtab_off = (strtab_off + len(strings) + 3) & ~3
shoff = symtab_off + len(symbols_out)

header = struct.pack(
    "<16sHHIIIIIHHHHHH",
    b"\x7fELF\x01\x01\x01", 2, 40, 1, reset_vec, 52, shoff,
    0x05000000, 52, 32, 1, 40, 10, 7,
)
segment = struct.pack("<8I", 1, start, flash_base, flash_base, len(payload), len(payload), 5, 256)
out = (
    (header + segment).ljust(start, b"\0")
    + payload
    + debug_line
    + debug_info
    + debug_abbrev
    + debug_str
    + shnames
    + bytes(strings)
).ljust(symtab_off, b"\0") + bytes(symbols_out) + bytes(40)

bss_size = bss_sec[5]
for nm, kind, flags, addr, offset, length in [
    (b".text", 1, 6, flash_base, start, len(payload)),
    (b".bss", 8, 3, sram_base, 0, bss_size),
    (b".debug_line", 1, 0, 0, line_off, len(debug_line)),
    (b".debug_info", 1, 0, 0, info_off, len(debug_info)),
    (b".debug_abbrev", 1, 0, 0, abbrev_off, len(debug_abbrev)),
    (b".debug_str", 1, 0, 0, dstr_off, len(debug_str)),
    (b".shstrtab", 3, 0, 0, shstr_off, len(shnames)),
    (b".strtab", 3, 0, 0, strtab_off, len(strings)),
]:
    out += struct.pack("<10I", shnames.index(nm), kind, flags, addr, offset, length, 0, 0, 1, 0)
out += struct.pack("<10I", shnames.index(b".symtab"), 2, 0, 0, symtab_off, len(symbols_out), 8, first_global_index, 4, 16)
destination.write_bytes(out)
