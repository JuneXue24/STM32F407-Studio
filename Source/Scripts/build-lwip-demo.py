#!/usr/bin/env python3
"""Build the v0.35.1 freestanding Cortex-M4 LwIP protocol stack ELF using Clang."""
import pathlib
import struct
import subprocess
import sys
import tempfile
from fixture_toolchain import clang_command

root = pathlib.Path(__file__).resolve().parent.parent
destination = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / "Firmware" / "lwip-stack.elf"
source = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else root / "Firmware" / "lwip-stack.c"

with tempfile.TemporaryDirectory(prefix="stm32-lwip-") as work:
    obj = pathlib.Path(work) / "lwip-stack.o"
    subprocess.run(
        clang_command() + [
            "--target=arm-none-eabi", "-mcpu=cortex-m4", "-mthumb",
            "-ffreestanding", "-fno-builtin", "-fno-common", "-O1",
            "-c", str(source), "-o", str(obj),
        ],
        check=True,
    )
    raw = obj.read_bytes()

off = struct.unpack_from("<I", raw, 32)[0]
size, count, shstr_idx = struct.unpack_from("<HHH", raw, 46)
sections = [struct.unpack_from("<10I", raw, off + size * i) for i in range(count)]


def sec_data(sec):
    return raw[sec[4]:sec[4] + sec[5]]


shstr = sec_data(sections[shstr_idx])
sec_names = [shstr[s[0]:].split(b"\0", 1)[0] for s in sections]
by_name = {nm: (idx, sections[idx]) for idx, nm in enumerate(sec_names)}

flash_base = 0x08000000
vec_bytes = 512  # 128 vectors (covers SysTick #15 and ETH IRQ61 -> #77)
code_base = flash_base + vec_bytes
sram_bss_base = 0x20001000  # Above telemetry (0x20000000) & DMA rings/bufs (0x20000400..0x20000BFF)

text_idx, text_sec = by_name[b".text"]
text = bytearray(sec_data(text_sec))
assert text, "Empty .text section"

# Pack any allocated .rodata* sections right after .text in flash
rodata_vaddr = {}
rodata_blob = bytearray()
for idx, sec in enumerate(sections):
    nm = sec_names[idx]
    if idx == text_idx or sec[5] == 0:
        continue
    if nm.startswith(b".rodata") and (sec[2] & 2):
        align = max(4, sec[8])
        while (len(text) + len(rodata_blob)) % align != 0:
            rodata_blob.append(0)
        rodata_vaddr[idx] = code_base + len(text) + len(rodata_blob)
        rodata_blob.extend(sec_data(sec))
    elif nm.startswith(b".data") and (sec[2] & 2):
        raise ValueError(f"Initialized .data section {nm!r} is not supported; initialize in Reset_Handler")

bss_vaddr = {}
bss_cursor = sram_bss_base
for idx, sec in enumerate(sections):
    nm = sec_names[idx]
    if sec[1] == 8 and (sec[2] & 2):  # SHT_NOBITS
        align = max(4, sec[8])
        if bss_cursor % align != 0:
            bss_cursor += align - (bss_cursor % align)
        bss_vaddr[idx] = bss_cursor
        bss_cursor += sec[5]

symtab_idx, symtab_sec = by_name[b".symtab"]
strtab_sec = sections[symtab_sec[6]]
sym_bytes = sec_data(symtab_sec)
str_bytes = sec_data(strtab_sec)
sym_entries = [struct.unpack_from("<IIIBBH", sym_bytes, i) for i in range(0, len(sym_bytes), 16)]


def sym_name(entry):
    return str_bytes[entry[0]:].split(b"\0", 1)[0]


def sym_vaddr(entry):
    shndx = entry[5]
    if shndx == 0:
        raise ValueError(f"Undefined external symbol: {sym_name(entry)!r}")
    if shndx == text_idx:
        return code_base + entry[1]
    if shndx in rodata_vaddr:
        return rodata_vaddr[shndx] + entry[1]
    if shndx in bss_vaddr:
        return bss_vaddr[shndx] + entry[1]
    raise ValueError(f"Unsupported symbol section {shndx} for {sym_name(entry)!r}")


func_offsets = {}
for entry in sym_entries:
    nm = sym_name(entry)
    if nm and entry[5] == text_idx and (entry[3] & 0xF) == 2:
        func_offsets[nm] = entry[1] & ~1

for required in (b"Reset_Handler", b"Default_Handler", b"SysTick_Handler"):
    assert required in func_offsets, f"Missing required handler {required!r}"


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


def patch_thm_branch(buf, pos, target_off, is_call):
    delta = target_off - pos - 4
    assert -16777216 <= delta < 16777216 and (delta % 2) == 0, f"Branch out of range: {delta}"
    s_bit = 1 if delta < 0 else 0
    imm10 = (delta >> 12) & 0x3FF
    imm11 = (delta >> 1) & 0x7FF
    i1 = (~((delta >> 23) & 1) ^ s_bit) & 1
    i2 = (~((delta >> 22) & 1) ^ s_bit) & 1
    hw1 = 0xF000 | (s_bit << 10) | imm10
    hw2 = (0xD000 if is_call else 0x9000) | (i1 << 13) | (i2 << 11) | imm11
    struct.pack_into("<HH", buf, pos, hw1, hw2)


if b".rel.text" in by_name:
    _, rel_text = by_name[b".rel.text"]
    for pos, info in struct.iter_unpack("<II", sec_data(rel_text)):
        rtype = info & 255
        sym = sym_entries[info >> 8]
        if rtype == 10:  # R_ARM_THM_CALL
            assert sym[5] == text_idx, f"Call to non-.text symbol {sym_name(sym)!r}"
            patch_thm_branch(text, pos, sym[1] & ~1, is_call=True)
        elif rtype == 30:  # R_ARM_THM_JUMP24
            assert sym[5] == text_idx, f"Jump to non-.text symbol {sym_name(sym)!r}"
            patch_thm_branch(text, pos, sym[1] & ~1, is_call=False)
        elif rtype == 2:  # R_ARM_ABS32
            addend = struct.unpack_from("<I", text, pos)[0]
            struct.pack_into("<I", text, pos, (sym_vaddr(sym) + addend) & 0xFFFFFFFF)
        elif rtype == 47:  # R_ARM_THM_MOVW_ABS_NC
            patch_movw_movt(text, pos, sym_vaddr(sym), is_movt=False)
        elif rtype == 48:  # R_ARM_THM_MOVT_ABS
            patch_movw_movt(text, pos, sym_vaddr(sym), is_movt=True)
        else:
            raise AssertionError(f"Unsupported .text relocation type {rtype} for {sym_name(sym)!r}")

default_vec = (code_base + func_offsets[b"Default_Handler"]) | 1
reset_vec = (code_base + func_offsets[b"Reset_Handler"]) | 1
systick_vec = (code_base + func_offsets[b"SysTick_Handler"]) | 1

vectors = [default_vec] * 128
vectors[0] = 0x20020000
vectors[1] = reset_vec
vectors[15] = systick_vec   # SysTick
if b"CAN1_RX0_IRQHandler" in func_offsets:
    vectors[36] = (code_base + func_offsets[b"CAN1_RX0_IRQHandler"]) | 1  # NVIC IRQ 20 (CAN1_RX0)
if b"CAN1_SCE_IRQHandler" in func_offsets:
    vectors[38] = (code_base + func_offsets[b"CAN1_SCE_IRQHandler"]) | 1  # NVIC IRQ 22 (CAN1_SCE)
if b"SPI3_IRQHandler" in func_offsets:
    vectors[67] = (code_base + func_offsets[b"SPI3_IRQHandler"]) | 1  # NVIC IRQ 51 (SPI3/I2S3)
if b"ETH_IRQHandler" in func_offsets:
    vectors[77] = (code_base + func_offsets[b"ETH_IRQHandler"]) | 1   # NVIC IRQ 61 (ETH)

payload = struct.pack("<128I", *vectors) + bytes(text) + bytes(rodata_blob)
start = 0x100
ident = b"\x7fELF\x01\x01\x01" + b"\x00" * 9
header = struct.pack(
    "<16sHHIIIIIHHHHHH",
    ident, 2, 40, 1, reset_vec, 52, 0,
    0x05000000, 52, 32, 1, 0, 0, 0,
)
segment = struct.pack("<8I", 1, start, flash_base, flash_base, len(payload), len(payload), 5, 0x100)
destination.parent.mkdir(parents=True, exist_ok=True)
destination.write_bytes((header + segment).ljust(start, b"\0") + payload)
print(f"{destination} ({len(payload)} bytes)")
