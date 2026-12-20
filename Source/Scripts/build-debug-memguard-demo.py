"""Build the v0.29.1 C Memory Guard & Stack Overflow demo ELF with DWARF 4 info and linker boundary symbols."""
import pathlib
import struct
import subprocess
import sys
import tempfile
from fixture_toolchain import clang_command

destination = pathlib.Path(sys.argv[1])
with tempfile.TemporaryDirectory() as work:
    obj = pathlib.Path(work) / "memguard-demo.o"
    subprocess.run(
        clang_command() + [
            "--target=arm-none-eabi", "-mcpu=cortex-m4", "-mthumb",
            "-gdwarf-4", "-fdebug-compilation-dir=.", "-ffreestanding", "-fno-common", "-O0",
            "-c", "debug-memguard-demo.c", "-o", str(obj),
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
stack_top = 0x20020000

text_idx, text_sec = by_name[b".text"]
bss_idx, bss_sec = by_name[b".bss"]
text = bytearray(sec_data(text_sec))
assert text

symtab_idx, symtab_sec = by_name[b".symtab"]
strtab_sec = sections[symtab_sec[6]]
sym_bytes = sec_data(symtab_sec)
str_bytes = sec_data(strtab_sec)
sym_entries = [struct.unpack_from("<IIIBBH", sym_bytes, i) for i in range(0, len(sym_bytes), 16)]


def sym_name(entry):
    return str_bytes[entry[0]:].split(b"\0", 1)[0]


def sym_vaddr(entry):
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

for required in [
    b"reset", b"init_memguard_zones", b"run_last_legal_byte_write",
    b"run_cross_boundary_write", b"run_task_stack_near_limit", b"memguard_park",
]:
    assert required in func_offsets, f"missing {required}: {func_offsets}"

bss_names = {nm: (addr, sz) for nm, addr, sz, _ in bss_globals}
for required_var in [
    b"g_memguard_scenario", b"g_memguard_record",
    b"g_sentinel_head", b"g_guarded_buf", b"g_sentinel_tail",
    b"g_task_stack_guard", b"g_task_stack", b"g_heap_pool",
]:
    assert required_var in bss_names, f"missing {required_var}: {bss_names}"


# 先验证交界两侧的真实 ELF 地址，禁止在布局变化时生成错误的演示固件。
for left, right in [(b"g_sentinel_head", b"g_guarded_buf"),
                    (b"g_guarded_buf", b"g_sentinel_tail"),
                    (b"g_task_stack_guard", b"g_task_stack")]:
    addr, size = bss_names[left]
    if addr + size != bss_names[right][0]:
        raise ValueError(f"non-contiguous demo zones: {left!r}, {right!r}")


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
            target_off = sym[1] & ~1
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
vectors = [0] * 128
vectors[0] = stack_top
vectors[1] = reset_vec
payload = struct.pack("<128I", *vectors) + bytes(text)

bss_size = bss_sec[5]
heap_base = bss_names[b"g_heap_pool"][0]
heap_limit = heap_base + bss_names[b"g_heap_pool"][1]
main_stack_limit = stack_top - 0x1000  # 4 KiB MSP region

shnames = b"\0.text\0.bss\0.debug_line\0.debug_info\0.debug_abbrev\0.debug_str\0.shstrtab\0.strtab\0.symtab\0"
strings = bytearray(b"\0")
symbols_out = bytearray(16)  # STN_UNDEF
local_syms = []
global_syms = []
for nm, addr, sz, st_info in sorted(func_symbols, key=lambda x: x[1]):
    entry = (nm, addr, sz, st_info, 1)
    if (st_info >> 4) == 0:
        local_syms.append(entry)
    else:
        global_syms.append(entry)
for nm, addr, sz, st_info in sorted(bss_globals, key=lambda x: x[1]):
    entry = (nm, addr, sz, st_info, 2)
    if (st_info >> 4) == 0:
        local_syms.append(entry)
    else:
        global_syms.append(entry)

# Linker-style boundary symbols (STB_GLOBAL = 1 << 4, STT_NOTYPE = 0 -> st_info = 0x10, SHN_ABS = 0xFFF1)
for nm, addr in [
    (b"_sbss", sram_base),
    (b"_ebss", sram_base + bss_size),
    (b"__HeapBase", heap_base),
    (b"__HeapLimit", heap_limit),
    (b"__StackLimit", main_stack_limit),
    (b"_estack", stack_top),
]:
    global_syms.append((nm, addr, 0, 0x10, 0xFFF1))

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
