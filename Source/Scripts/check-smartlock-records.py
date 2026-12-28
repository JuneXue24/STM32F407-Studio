#!/usr/bin/env python3
"""Synthetic two-page enrollment and factory-reset lesson. Never accepts user images."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile


FIXTURE = Path(__file__).resolve().parents[1] / "Tests/Fixtures/SmartLock/EEPROMRecord.c"
MODES = {"c02": (256, 0x20, 0x28), "c04": (512, 0x120, 0x130)}


def build(root):
    (root / "layout.ld").write_text("SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }\n")
    for action, name in enumerate(("boot", "store", "clear")):
        subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-Os", "-ffreestanding",
                        "-Wall", "-Wextra", "-Werror", "-nostdlib", "-ffunction-sections",
                        "-Wl,--gc-sections,-T,layout.ld,-e,reset,-z,max-page-size=256",
                        f"-DLESSON={action}", FIXTURE, "-o", f"{name}.elf"], cwd=root, check=True)


def exercise(root, helper, renode, mode):
    size, header, slot = MODES[mode]
    protected = "protected-c02" if mode == "c02" else "protected"
    # Guards outside the two records must survive even explicit factory reset.
    blank = bytearray([255]) * size
    blank[0], blank[header - 1], blank[slot + 2], blank[-1] = 1, 2, 3, 4
    ready = blank.copy()
    ready[header:header + 2] = bytes([0xa5, 0x5a])
    stored = ready.copy()
    stored[slot:slot + 2] = bytes([0x42, 0xbd])
    corrupt = stored.copy()
    corrupt[slot] ^= 1
    env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTLOCK_")}
    source = root / f"{mode}-0.bin"
    source.write_bytes(blank)

    def step(label, program, expected, code, writes, *, cut=None, protect=False):
        nonlocal source
        before = source.read_bytes()
        output = root / f"{mode}-{label}.bin"
        command = [helper, "--smartlock", renode, program + ".elf",
                   "--eeprom", protected if protect else mode,
                   "--eeprom-in", source, "--eeprom-out", output]
        if cut is not None:
            command += ["--eeprom-cut-ms", str(cut)]
        result = subprocess.run(command, cwd=root, env=env, capture_output=True, text=True, timeout=600)
        if result.returncode:
            raise ValueError(f"{label}: CLI {result.returncode} {result.stderr[-400:]}")
        lines = result.stdout.splitlines()
        summary = [line for line in lines if line.startswith("EEPROM ·")]
        tx = [line.rstrip() for line in lines if line.startswith("USART1 TX ")]
        outcome = [line for line in lines if line.startswith("EEPROM 模拟掉电")]
        expected_tx = "USART1 TX 0 B ·" if cut else f"USART1 TX 1 B · {code:02X}"
        expected_cut = [f"EEPROM 模拟掉电 · {cut} ms · 写周期内，丢弃未完成页"] if cut else []
        if (len(summary) != 1 or f"写入 {writes} 次" not in summary[0]
                or not summary[0].endswith(f"写保护拦截 {int(protect)}")
                or tx != [expected_tx] or outcome != expected_cut or "[WARNING]" in result.stdout
                or source.read_bytes() != before or output.read_bytes() != expected):
            raise ValueError(f"{mode} {label} mismatch: {tx} {summary} {outcome}")
        print(f"PASS {mode} · {label} · {writes} commits · {size} bytes checked", flush=True)
        source = output

    step("protected-boot", "boot", blank, 0x14, 0, protect=True)
    step("initialize", "boot", ready, 0x10, 1)
    step("protected-store", "store", ready, 0x14, 0, protect=True)
    step("interrupted-store", "store", ready, None, 0, cut=1)
    step("empty-slot", "boot", ready, 0x16, 0)
    step("enroll", "store", stored, 0x11, 1)
    step("protected-clear", "clear", stored, 0x14, 0, protect=True)
    step("reboot", "boot", stored, 0x12, 0)
    step("duplicate", "store", stored, 0x12, 0)
    source = root / f"{mode}-damaged.bin"
    source.write_bytes(corrupt)
    step("reject-damaged", "boot", corrupt, 0x15, 0)
    step("interrupted-clear", "clear", ready, None, 1, cut=7)
    step("recover", "boot", ready, 0x16, 0)
    step("clear", "clear", blank, 0x13, 1)
    step("first-again", "boot", ready, 0x10, 1)
    step("enroll-again", "store", stored, 0x11, 1)
    step("full-clear", "clear", blank, 0x13, 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--case", choices=MODES)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="smart-records-") as temp:
        root = Path(temp)
        build(root)
        for mode in [args.case] if args.case else MODES:
            exercise(root, args.helper.resolve(strict=True), args.renode.resolve(strict=True), mode)


if __name__ == "__main__":
    main()
