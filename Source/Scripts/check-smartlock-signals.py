#!/usr/bin/env python3
"""F401 timer channel and USART2 isolation. No actuator, external link or user image."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ASSETS = Path(__file__).resolve().parents[1] / "Sources/LabCore/Resources"
MODELS = ("XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD")
TIMER2, TIMER3 = 0x40000000, 0x40000400


def write(address, value):
    return f"sysbus WriteDoubleWord {address:#x} {value:#x}"


def program(capture):
    # Renode resolves a relative file backend under its installation directory.
    # Construct the monitor token only from the generated private path.
    if not re.fullmatch(r"/tmp/studio-signals-[a-z0-9_]+/uart2[.]bin", str(capture)):
        raise ValueError("unexpected temporary file path")
    commands = [f"include @{name}.cs" for name in MODELS] + [
        'mach create "studio_signals"', "machine LoadPlatformDescription @SmartLockF401.repl",
        # WFI, branch back to WFI. Only the isolated monitor drives the experiment.
        write(0x08000000, 0x20018000), write(0x08000004, 0x08000009),
        write(0x08000008, 0xE7FDBF30), "sysbus.cpu VectorTableOffset 0x08000000",
        "sysbus.cpu SP 0x20018000", "sysbus.cpu PC 0x08000009",
        f"sysbus.usart2 CreateFileBackend @{capture}",
        write(0x40023840, (1 << 17) | 3), write(0x40004408, 365), write(0x4000440C, 0x2008),
    ]
    commands += [write(0x40004404, byte) for byte in b"LAB\n"]
    # Observe internal channels only. Do not program GPIO AFs or infer J3 levels.
    for base, mode, enable, compare, width in (
        (TIMER3, 0x60, 1, 0x34, 250), (TIMER2, 0x6000, 0x10, 0x38, 750)
    ):
        commands += [write(base + offset, value) for offset, value in (
            (0x28, 83), (0x2C, 999), (0x18, mode), (compare, width),
            (0x14, 1), (0x20, enable), (0, 1)
        )]
    snapshot = ["sysbus.timer3 ChannelSnapshot", "sysbus.timer2 ChannelSnapshot"]
    for delta in (100, 300, 400, 300):
        commands += [f'emulation RunFor "0.{delta:06d}"', *snapshot]
    for base in (TIMER3, TIMER2):
        commands += [write(base + 0x20, 0), *snapshot]
    commands += [f"sysbus.usart2 CloseFileBackend @{capture}",
                 "sysbus.uart1Capture DrainBuffer", "sysbus.uart6Capture DrainBuffer", "quit"]
    return "\n".join(commands) + "\n"


def check(log, payload):
    failures = [line for line in log.splitlines()
                if re.search(r"\[ERROR\]|\[WARNING\]|error executing|No such command|Bad parameters", line)
                and "Translation cache size" not in line]
    if failures:
        raise ValueError(failures[:3])
    buffers = [row.strip() for row in log.splitlines() if row.strip().startswith("BUFFER_")]
    if payload != b"LAB\n" or buffers != ["BUFFER_0 0", "BUFFER_0 0"]:
        raise ValueError(f"isolated USART2 {payload!r} or USART1/6 {buffers} mismatch")
    expected = {
        3: (1, 250, [(1, 1), (1, 0), (1, 0), (1, 1), (0, 0), (0, 0)]),
        2: (2, 750, [(1, 1), (1, 1), (1, 0), (1, 1), (1, 1), (0, 0)]),
    }
    for timer, (channel, width, samples) in expected.items():
        observed = []
        for row in re.findall(rf"^TIMCH_{timer} [^|\n]*\|(.+)$", log, re.M):
            channels = row.split(";")
            if len(channels) != 4:
                raise ValueError("truncated timer snapshot")
            fields = channels[channel - 1].split(",")
            if (len(fields) != 11 or fields[:3] != [str(channel), "0", "6"]
                    or int(fields[5], 16) != width):
                raise ValueError(fields)
            observed.append((int(fields[3]), int(fields[4])))
        if observed != samples:
            raise ValueError(f"TIM{timer} CH{channel} {observed} != {samples}")
        print(f"PASS TIM{timer} CH{channel} · {width} µs / 1000 µs · internal samples {observed}")
    print("PASS synthetic USART2 TX · LAB + LF · USART1/6 silent · no external routing")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="studio-signals-", dir="/tmp") as temp:
        root = Path(temp)
        for name in [model + ".cs" for model in MODELS] + ["SmartLockF401.repl"]:
            shutil.copy(ASSETS / name, root)
        capture = root / "uart2.bin"
        result = subprocess.run([args.renode.resolve(strict=True), "--disable-gui", "--console", "--plain", "-P", "-1"],
                                cwd=root, input=program(capture), text=True, check=True, timeout=360,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                env={**os.environ, "TMPDIR": temp, "XYD_SESSION_ROOT": temp})
        check(result.stdout, capture.read_bytes() if capture.is_file() else None)


if __name__ == "__main__":
    main()
