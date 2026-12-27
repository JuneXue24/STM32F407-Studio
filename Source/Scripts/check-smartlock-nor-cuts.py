#!/usr/bin/env python3
"""Check synthetic SPI1 power cuts, recovery and full-array protection on four teaching models."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


SOURCE = Path(__file__).resolve().parents[1]
ASSETS = SOURCE / "Sources/LabCore/Resources"
FIXTURE = SOURCE / "Tests/Fixtures/SmartLock/NORInterrupt.c"
MODELS = ("XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD", "XYDStorage")
CAPACITIES = {f"w25q{16 << n}": 21+n for n in range(4)}
NOR = "sysbus.spi1.nor"


def build(root):
    (root / "layout.ld").write_text("SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }\n")
    subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-Os", "-ffreestanding",
                    "-Wall", "-Wextra", "-Werror", "-nostdlib", "-ffunction-sections",
                    "-Wl,--gc-sections,-T,layout.ld,-e,reset,-z,max-page-size=256",
                    FIXTURE, "-o", "interrupt.elf"], cwd=root, check=True)
    for model in MODELS:
        shutil.copy(ASSETS / (model + ".cs"), root)


def run(root, renode, mode):
    exponent = CAPACITIES[mode]
    size = 1 << exponent
    seed = bytearray([255]) * size
    seed[0], seed[-1] = 0x37, 0x71
    seed[0x200:0x300] = bytes([0xf7]) * 256
    seed[0x1000:0x2000] = bytes([0x5a]) * 4096
    image = root / "lesson.bin"
    image.write_bytes(seed)
    (root / "interrupt.repl").write_text((ASSETS / "SmartLockF401.repl").read_text() + f"""
nor: Lab.XYDNor @ spi1
    capacityBytes: {size}
    jedecCapacityId: {exponent}
    deviceId: {exponent-1}
gpioPortA:
    4 -> nor@0
""")
    commands = ["logLevel 2"] + [f"include @{model}.cs" for model in MODELS]
    commands += ['mach create "nor"', "machine LoadPlatformDescription @interrupt.repl",
                 "macro reset", '"""', "sysbus LoadELF @interrupt.elf",
                 "sysbus.cpu VectorTableOffset 0x08000000", f"{NOR} UseFile @lesson.bin",
                 '"""', "runMacro $reset"]
    for step in range(1, 6):
        if step != 1:
            commands.append("machine Reset")
        commands += [f"sysbus WriteDoubleWord 0x20000020 {step}",
                     'emulation RunFor "0.001"' if step <= 3 else 'emulation RunFor "0.004"',
                     "sysbus ReadDoubleWord 0x20000000", "sysbus ReadDoubleWord 0x20000004",
                     "sysbus ReadDoubleWord 0x20000018", "sysbus ReadDoubleWord 0xE000ED04"]
        if step <= 3:
            commands += [f'{NOR} InjectPowerCut 50 "torn_write"', 'emulation RunFor "0.025"']
        commands.append(f"{NOR} Counters")
    (root / "interrupt.resc").write_text("\n".join(commands)+"\n")
    result = subprocess.run([renode, "--disable-gui", "--console", "--plain", "-P", "-1"],
                            cwd=root, input="include @interrupt.resc\nquit\n", text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=True, timeout=360,
                            env={**os.environ, "XYD_SESSION_ROOT": str(root), "TMPDIR": str(root)})
    expected = seed.copy()
    expected[0x2fe:0x300] = bytes([0x20, 0x21])
    expected[0x200:0x202] = bytes([0x22, 0x23])
    expected[0x1000:0x1800] = bytes([255]) * 2048
    verify(result.stdout, exponent)
    if image.read_bytes() != expected:
        raise ValueError(f"{mode} output differs from expected partial writes or guard bytes")
    print(f"PASS {mode} · 5 boots · partial page, sector, cancelled status, write protection · {size} B", flush=True)


def verify(log, exponent):
    errors = [line for line in log.splitlines() if re.search(
        r"\[ERROR\]|\[WARNING\]|Error E|error executing|No such command|Bad parameters", line)
        and "Translation cache size" not in line]
    words = [int(word, 16) for word in re.findall(r"^0x[\da-fA-F]+$", log, re.M)]
    if errors or len(words) != 20:
        raise ValueError(f"Renode error: {errors[:5]} {log[-900:]}")
    # This model keeps WEL set during BUSY until Complete or InjectPowerCut.
    for i, status in enumerate([3, 3, 3, 3, 0x1c]):
        code, id_value, observed, exception = words[4*i:4*i+4]
        if (code, id_value, observed, exception & 511) != (0x2501+i, 0xef4000+exponent, status, 0):
            raise ValueError(f"boot {i+1} CPU sample mismatch {words[4*i:4*i+4]}")
    cuts = [line.strip() for line in log.splitlines() if line.strip().startswith("NORCUT_")]
    if cuts != ["NORCUT_page_program 000200 256 4", "NORCUT_sector_erase 001000 4096 2048",
                "NORCUT_status_write 000000 2 0"]:
        raise ValueError(f"wrong cut reports {cuts}")
    counts = [line.strip().split()[1:] for line in log.splitlines() if line.strip().startswith("NORCOUNTS_ ")]
    if len(counts) != 5:
        raise ValueError("missing counters")
    for i, values in enumerate(counts):
        if (len(values) != 7 or not all(v.isdecimal() for v in values) or int(values[0]) != [21, 13, 63, 63, 84][i]
                or list(map(int, values[1:])) != [0 if i < 2 else 10, 0, 0, 0, 0, 0 if i < 3 else 28]):
            raise ValueError(f"boot {i+1} unexpected NOR counters: {values}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--case", choices=CAPACITIES)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="smart-nor-cuts-") as directory:
        root = Path(directory)
        build(root)
        for case in [args.case] if args.case else CAPACITIES:
            run(root, args.renode.resolve(strict=True), case)


if __name__ == "__main__":
    main()
