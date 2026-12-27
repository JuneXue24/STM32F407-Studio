#!/usr/bin/env python3
"""Verify completed SPI1 programming and erase, then read back seeded sector edges."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile


SOURCE = Path(__file__).resolve().parents[1]
MODES = {"w25q16": 21, "w25q32": 22, "w25q64": 23, "w25q128": 24}


def run(args, root, *options):
    env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTLOCK_")}
    result = subprocess.run([args.helper.resolve(strict=True), "--smartlock", args.renode.resolve(strict=True),
                             *options], cwd=root, env=env, text=True, capture_output=True, timeout=600)
    if result.returncode or "[WARNING]" in result.stdout:
        raise ValueError(f"unexpected warning or CLI exit {result.returncode}: {result.stderr[-500:]}")
    return result.stdout.splitlines()


def check(args, root, mode):
    power = MODES[mode]
    size = 1 << power
    first, second = root / f"{mode} first.bin", root / f"{mode} copy.bin"
    run(args, root, "--nor", mode, "--nor-out", first)
    expected = bytearray([255]) * size
    expected[0] = 0x5a
    if first.read_bytes() != expected:
        raise ValueError(f"{mode} programming or completed sector erase mismatch")
    # Only modify the synthetic test copy. Mark both a sector edge and the top address.
    expected[4096], expected[-1] = 0x69, 0xc3
    first.write_bytes(expected)
    lines = run(args, root, "read.elf", "--nor", mode, "--nor-in", first, "--nor-out", second)
    summary = [row for row in lines if row.startswith("SPI1 ·")]
    serial = [row for row in lines if row.startswith("USART1 TX ")]
    if (len(summary) != 1 or not summary[0].endswith("读取 4 B · 编程 0 次 · 擦除 0 次")
            or serial != [f"USART1 TX 1 B · {power:02X}"]
            or first.read_bytes() != expected or second.read_bytes() != expected):
        raise ValueError(f"{mode} readback mismatch: {summary}, {serial}")
    print(f"PASS {mode} · {size} B · program, erase, cold boot, sector boundary and last byte", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--case", choices=MODES)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="smart-nor-") as temp:
        root = Path(temp)
        (root / "read.ld").write_text("SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }\n")
        subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-Os", "-ffreestanding",
                        "-Wall", "-Wextra", "-Werror", "-nostdlib", "-ffunction-sections",
                        "-Wl,--gc-sections,-T,read.ld,-e,reset,-z,max-page-size=256",
                        SOURCE / "Tests/Fixtures/SmartLock/NORReadback.c", "-o", "read.elf"],
                       cwd=root, check=True)
        for mode in [args.case] if args.case else MODES:
            check(args, root, mode)


if __name__ == "__main__":
    main()
