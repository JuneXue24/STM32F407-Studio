#!/usr/bin/env python3
"""Exercise two synthetic EEPROM copies. Takes no external images or identity data."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parents[1]
MODES = {"c02": (256, 0x40, 0x48), "c04": (512, 0x140, 0x150)}
EXAMPLE_A = bytes.fromhex("D1 25 80 07 12 34 56 78")
EXAMPLE_B = bytes.fromhex("D1 25 80 08 20 26 12 28")
PROGRAMS = ("inspect", "initialize", "repair")


def build(root):
    (root / "layout.ld").write_text("SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }\n")
    for action, name in enumerate(PROGRAMS):
        subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-Os", "-ffreestanding",
                        "-Wall", "-Wextra", "-Werror", "-nostdlib", "-ffunction-sections",
                        "-Wl,--gc-sections,-T,layout.ld,-e,reset,-z,max-page-size=256",
                        f"-DLESSON={action}", SOURCE / "Tests/Fixtures/SmartLock/EEPROMMirror.c",
                        "-o", f"{name}.elf"], cwd=root, check=True)


def image(mode, primary, backup):
    size, first, second = MODES[mode]
    seed = bytearray([255]) * size
    # Cover media edges, the gap on C04, and the bytes just outside the lesson.
    seed[0], seed[first-1], seed[second+8], seed[-1] = 1, 2, 3, 4
    if second-first > 8:
        seed[first+8:second] = bytes(range(second-first-8))
    for at, data in [(first, primary), (second, backup)]:
        if data is not None:
            if len(data) != 8:
                raise ValueError("expected an eight-byte synthetic record")
            seed[at:at+8] = data
    return bytes(seed)


def check(log, result, writes, protected):
    lines = log.splitlines()
    tx = [line.rstrip() for line in lines if line.startswith("USART1 TX ")]
    summary = [line for line in lines if line.startswith("EEPROM ·")]
    cut = [line for line in lines if line.startswith("EEPROM 模拟掉电")]
    if result is None:
        expected_tx = "USART1 TX 0 B ·"
        expected_cut = ["EEPROM 模拟掉电 · 7 ms · 写周期内，丢弃未完成页"]
    else:
        expected_tx = f"USART1 TX 1 B · {result:02X}"
        expected_cut = []
    if (len(summary) != 1 or f"写入 {writes} 次" not in summary[0]
            or not summary[0].endswith(f"写保护拦截 {int(protected)}")
            or tx != [expected_tx] or cut != expected_cut or "[WARNING]" in log or "[ERROR]" in log):
        raise ValueError(f"unexpected mirror result: {tx}, {summary}, {cut}")


def exercise(root, helper, renode, mode):
    env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTLOCK_")}

    def step(name, program, current, expected, result, writes, protected=False):
        source = root / f"{mode}-{name}-source.bin"
        output = root / f"{mode}-{name}-output.bin"
        source.write_bytes(current)
        model = ("protected-c02" if mode == "c02" else "protected") if protected else mode
        args = [helper, "--smartlock", renode, program + ".elf", "--eeprom", model,
                "--eeprom-in", source, "--eeprom-out", output]
        if result is None:
            args += ["--eeprom-cut-ms", "7"]
        process = subprocess.run(args, cwd=root, env=env, capture_output=True, text=True, timeout=600, check=True)
        check(process.stdout, result, writes, protected)
        actual = output.read_bytes()
        if actual != expected or source.read_bytes() != current:
            raise ValueError(f"{mode} {name} unexpected source or destination contents")
        print(f"PASS {mode} · {name} · {writes} commits · {len(actual)} B", flush=True)
        return actual

    blank = image(mode, None, None)
    pair = image(mode, EXAMPLE_A, EXAMPLE_A)
    first = image(mode, EXAMPLE_A, None)
    partial = step("cut-second-page", "initialize", blank, first, None, 1)
    partial = step("detect-partial", "inspect", partial, first, 0x33, 0)
    restored = step("recover-backup", "repair", partial, pair, 0x35, 1)
    step("cold-readback", "inspect", restored, pair, 0x32, 0)
    damaged = bytes([0xd0]) + EXAMPLE_B[1:]
    right = image(mode, damaged, EXAMPLE_B)
    right = step("protected", "repair", right, right, 0x39, 0, True)
    step("recover-primary", "repair", right, image(mode, EXAMPLE_B, EXAMPLE_B), 0x36, 1)
    conflict = image(mode, EXAMPLE_A, EXAMPLE_B)
    step("preserve-conflict", "repair", conflict, conflict, 0x38, 0)
    invalid = image(mode, damaged, damaged)
    step("preserve-damage", "repair", invalid, invalid, 0x37, 0)
    step("initialize-both", "initialize", blank, pair, 0x31, 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--case", choices=MODES)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="smart-mirror-") as temp:
        root = Path(temp)
        build(root)
        for mode in [args.case] if args.case else MODES:
            exercise(root, args.helper.resolve(strict=True), args.renode.resolve(strict=True), mode)


if __name__ == "__main__":
    main()
