#!/usr/bin/env python3
"""Synthetic first-boot marker over software I2C. No course image or physical device."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


SOURCE = Path(__file__).resolve().parents[1]
ASSETS = SOURCE / "Sources/LabCore/Resources"
MODELS = ("XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD", "XYDSmartEEPROM")
MODES = {"c02": (256, 0x20), "c04": (512, 0x120)}


def build(root):
    ld = root / "boot.ld"
    ld.write_text("SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }\n")
    subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-Os", "-ffreestanding",
                    "-Wall", "-Wextra", "-Werror", "-nostdlib", "-ffunction-sections",
                    "-Wl,--gc-sections,-T,boot.ld,-e,reset,-z,max-page-size=256",
                    SOURCE / "Tests/Fixtures/SmartLock/EEPROMBoot.c", "-o", "boot.elf"],
                   cwd=root, check=True)


def reset_check(root, renode, mode):
    for model in MODELS:
        shutil.copy(ASSETS / (model + ".cs"), root)
    (root / "boot.repl").write_text((ASSETS / "SmartLockF401.repl").read_text() + f"""
eeprom: Lab.XYDSmartEEPROM @ sysbus
    port: gpioPortC
    scenario: "{mode}"
gpioPortA:
    8 -> eeprom@0
gpioPortC:
    9 -> eeprom@1
""")
    commands = ["logLevel 2"] + [f"include @{model}.cs" for model in MODELS]
    commands += ['mach create "smartlock"', "machine LoadPlatformDescription @boot.repl",
                 "sysbus.eeprom Attach", "macro reset", '"""',
                 "sysbus LoadELF @boot.elf", "sysbus.cpu VectorTableOffset 0x08000000",
                 '"""', "runMacro $reset"]
    for iteration in range(2):
        if iteration:
            commands.append("machine Reset")
        commands += ['emulation RunFor "0.020"',
                     "sysbus ReadDoubleWord 0x20000000", "sysbus ReadDoubleWord 0x20000004",
                     "sysbus ReadDoubleWord 0x20000018", "sysbus ReadDoubleWord 0xE000ED04"]
    (root / "boot.resc").write_text("\n".join(commands) + "\n")
    result = subprocess.run([renode, "--disable-gui", "--console", "--plain", "-P", "-1"],
                            cwd=root, input="include @boot.resc\nquit\n", text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=True, timeout=360,
                            env={**os.environ, "XYD_SESSION_ROOT": str(root), "TMPDIR": str(root)})
    log = result.stdout
    errors = [line for line in log.splitlines() if re.search(
        r"\[ERROR\]|\[WARNING\]|Error E|error executing|No such command|Bad parameters", line)
        and "Translation cache size" not in line]
    if errors:
        raise ValueError(errors[:5])
    values = [int(word, 16) for word in re.findall(r"^0x[\da-fA-F]+$", log, re.M)]
    offset = MODES[mode][1]
    if (len(values) != 8 or values[:3] != [1, offset, 0xffff] or values[4:7] != [2, offset, 0xa55a]
            or values[3] & 511 or values[7] & 511):
        raise ValueError(f"{mode} reset or marker mismatch {values}, {log[-1400:]!r}")
    print(f"PASS {mode} · first boot → machine reset → marker retained", flush=True)


def cold_boot_check(root, renode, helper, mode):
    size, offset = MODES[mode]
    blank = b"\xff" * size
    stored = blank[:offset] + b"\xa5\x5a" + blank[offset + 2:]
    damaged = stored[:offset] + b"\x00" + stored[offset + 1:]
    first = root / f"{mode} first.bin"
    corrupt = root / f"{mode} corrupt.bin"
    corrupt.write_bytes(damaged)
    cases = [
        (mode, None, first, stored, 4, 1, 0, 1),
        (mode, first, root / f"{mode} second.bin", stored, 2, 0, 0, 2),
        (mode, corrupt, root / f"{mode} preserved.bin", damaged, 2, 0, 0, 3),
    ]
    if mode == "c04":
        cases.append(("protected", None, root / "protected.bin", blank, 4, 0, 1, 4))
    env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTLOCK_")}
    for scenario, source, output, expected, reads, writes, blocked, code in cases:
        args = [helper, "--smartlock", renode, root / "boot.elf", "--eeprom", scenario,
                "--eeprom-out", output]
        if source:
            before = source.read_bytes()
            args += ["--eeprom-in", source]
        result = subprocess.run(args, cwd=root, env=env, capture_output=True, text=True, timeout=600)
        if result.returncode:
            raise ValueError(f"{scenario}: CLI {result.returncode} {result.stderr[-500:]}")
        reports = [row for row in result.stdout.splitlines() if row.startswith("EEPROM ·")]
        serial = [line for line in result.stdout.splitlines() if line.startswith("USART1 TX ")]
        if (serial != [f"USART1 TX 1 B · {code:02X}"] or len(reports) != 1 or f"读 {reads} B · 写入 {writes} 次" not in reports[0]
                or not reports[0].endswith(f"写保护拦截 {blocked}") or "[WARNING]" in result.stdout
                or output.read_bytes() != expected or (source and before != source.read_bytes())):
            raise ValueError(f"{scenario} unexpected read/write counts, warning or changed bytes: {reports}, {serial}")
        print(f"PASS {scenario} · {output.stem} · {size} bytes checked", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--helper", type=Path, help="also exercise separate Studio CLI cold boots")
    parser.add_argument("--cold-only", action="store_true", help="skip the standalone reset check")
    args = parser.parse_args()
    if args.cold_only and not args.helper:
        parser.error("--cold-only needs --helper")
    with tempfile.TemporaryDirectory(prefix="studio-eeprom-") as temp:
        root = Path(temp)
        build(root)
        for mode in MODES:
            if not args.cold_only:
                reset_check(root, args.renode.resolve(strict=True), mode)
            if args.helper:
                cold_boot_check(root, args.renode.resolve(strict=True), args.helper.resolve(strict=True), mode)


if __name__ == "__main__":
    main()
