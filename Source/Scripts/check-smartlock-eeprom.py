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


def build(root, buffered=False):
    ld = root / "boot.ld"
    ld.write_text("SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }\n")
    subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-Os", "-ffreestanding",
                    "-Wall", "-Wextra", "-Werror", "-nostdlib", "-ffunction-sections",
                    "-Wl,--gc-sections,-T,boot.ld,-e,reset,-z,max-page-size=256",
                    *(["-DHOLD_BEFORE_STOP"] if buffered else []),
                    SOURCE / "Tests/Fixtures/SmartLock/EEPROMBoot.c", "-o", "hold.elf" if buffered else "boot.elf"],
                   cwd=root, check=True)


def page_write(address, values):
    """Paused-CPU bus stimulus. Include every ninth clock without driving an ACK."""
    if not 0 <= address < 512:
        raise ValueError("expected a nine-bit EEPROM address")
    commands = []

    def line(which, value):
        commands.append(f"sysbus.eeprom OnGPIO {which} {str(bool(value)).lower()}")

    line(0, 0)
    line(1, 1)
    line(0, 1)
    line(1, 0)
    line(0, 0)
    for byte in [0xa0 | ((address >> 7) & 2), address & 255, *values]:
        for bit in range(7, -1, -1):
            line(1, byte & (1 << bit))
            line(0, 1)
            line(0, 0)
        line(1, 1)
        line(0, 1)
        line(0, 0)
    line(1, 0)
    line(0, 1)
    line(1, 1)
    return commands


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
    # Separate exact write-cycle checks from the firmware-driven reset above.
    commands.append("sysbus.cpu IsHalted true")
    for address, us in [(0x3f, 4999), (0x4f, 5000), (0x5f, 5001)]:
        commands += page_write(address, [0x12, 0x34])
        commands += [f'emulation RunFor "0.{us:06d}"', "sysbus.eeprom PowerCut"]
    # A powered MCU reset must preserve a STOP-accepted write and its deadline.
    # At 4999 us it can still be cut. At 5000 us it must have committed.
    for address, remaining in [(0x6f, 2999), (0x7f, 3000)]:
        commands += page_write(address, [0x12, 0x34])
        commands += ['emulation RunFor "0.002"', "machine Reset", "sysbus.cpu IsHalted true",
                     f'emulation RunFor "0.{remaining:06d}"', "sysbus.eeprom PowerCut"]
    # Without a STOP, reset clears the serial buffer and no future write appears.
    commands += page_write(0x8f, [0x56, 0x78])[:-3]
    commands += ["machine Reset", "sysbus.cpu IsHalted true", 'emulation RunFor "0.006"',
                 "sysbus.eeprom PowerCut"]
    # One 18-byte transaction at each bank end. The internal page buffer wraps,
    # so earlier values for a repeated address must not reach neighboring pages.
    bank_ends = [0xff] if mode == "c02" else [0xff, 0x1ff]
    for address in bank_ends:
        commands += page_write(address, range(18))
        commands += ['emulation RunFor "0.005"', "sysbus.eeprom PowerCut"]
    commands.append("sysbus.eeprom SaveImage")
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
    cuts = [row.strip() for row in log.splitlines() if row.strip().startswith("EE_CUT_")]
    expected = bytearray([255]) * MODES[mode][0]
    expected[offset:offset + 2] = bytes([0xa5, 0x5a])
    for address in [0x4f, 0x5f, 0x7f]:
        expected[address] = 0x12
        expected[address & ~(7 if mode == "c02" else 15)] = 0x34
    # Independently enumerate the final slots in ascending address order.
    page = bytes([17, 10, 11, 12, 13, 14, 15, 16] if mode == "c02" else [17, *range(2, 17)])
    for address in bank_ends:
        expected[address+1-len(page):address+1] = page
    actual = (root / "eeprom-result.bin").read_bytes()
    statuses = ["EE_CUT_PENDING", "EE_CUT_IDLE", "EE_CUT_IDLE"] * 2 + ["EE_CUT_IDLE"] * len(bank_ends)
    if cuts != statuses or actual != expected:
        changed = [i for i, (a, b) in enumerate(zip(expected, actual)) if a != b]
        raise ValueError(f"{mode} write-cycle or page wrap mismatch: {cuts}, offsets {changed[:10]}")
    print(f"PASS {mode} · reset before STOP and at 2 ms, 18-byte bank-end wrap and 4999 / 5000 / 5001 us cuts", flush=True)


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
    protected = "protected-c02" if mode == "c02" else "protected"
    cases.append((protected, None, root / f"{protected}.bin", blank, 4, 0, 1, 4))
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


def cut_check(root, renode, helper, mode):
    size, offset = MODES[mode]
    # Distinct untouched bytes catch unintended page or whole-image resets.
    seed = bytearray([255]) * size
    seed[offset - 1], seed[offset + 2] = 0x33, 0xcc
    stored = seed.copy()
    stored[offset:offset+2] = bytes([0xa5, 0x5a])
    source = root / f"{mode} seed.bin"
    source.write_bytes(seed)
    env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTLOCK_")}
    cases = [("hold.elf", 1, "STOP 前，丢弃页缓冲", seed, 0),
             ("boot.elf", 1, "写周期内，丢弃未完成页", seed, 0),
             ("boot.elf", 10, "无待提交页", stored, 1)]
    for i, (name, ms, state, expected, writes) in enumerate(cases):
        output = root / f"{mode} cut-{i}.bin"
        command = [helper, "--smartlock", renode, name, "--eeprom", mode,
                   "--eeprom-in", source, "--eeprom-out", output, "--eeprom-cut-ms", str(ms)]
        result = subprocess.run(command, cwd=root, env=env, capture_output=True, text=True, timeout=600)
        if result.returncode:
            raise ValueError(f"{mode} {ms} ms: CLI {result.returncode}, {result.stderr[-500:]}")
        lines = result.stdout.splitlines()
        outcome = [row for row in lines if row.startswith("EEPROM 模拟掉电")]
        reports = [row for row in lines if row.startswith("EEPROM ·")]
        if (outcome != [f"EEPROM 模拟掉电 · {ms} ms · {state}"] or len(reports) != 1
                or f"写入 {writes} 次" not in reports[0] or "[WARNING]" in result.stdout
                or source.read_bytes() != seed or output.read_bytes() != expected):
            raise ValueError(f"{mode} {ms} ms: cut mismatch {outcome} {reports}")
        print(f"PASS {mode} · {ms} ms · {state} · {size} bytes checked", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--helper", type=Path, help="also exercise separate Studio CLI cold boots")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--cold-only", action="store_true", help="only run independent cold boots")
    group.add_argument("--cut-only", action="store_true", help="only run the simulated power cuts")
    args = parser.parse_args()
    if (args.cold_only or args.cut_only) and not args.helper:
        parser.error("--cold-only / --cut-only needs --helper")
    with tempfile.TemporaryDirectory(prefix="studio-eeprom-") as temp:
        root = Path(temp)
        build(root)
        if args.helper and not args.cold_only:
            build(root, buffered=True)
        for mode in MODES:
            if not (args.cold_only or args.cut_only):
                reset_check(root, args.renode.resolve(strict=True), mode)
            if args.helper and not args.cold_only:
                cut_check(root, args.renode.resolve(strict=True), args.helper.resolve(strict=True), mode)
            if args.helper and not args.cut_only:
                cold_boot_check(root, args.renode.resolve(strict=True), args.helper.resolve(strict=True), mode)


if __name__ == "__main__":
    main()
