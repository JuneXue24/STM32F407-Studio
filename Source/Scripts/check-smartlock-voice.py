#!/usr/bin/env python3
"""Standalone NV400F test. No Swift, user firmware, sound files or hardware."""
import argparse
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile

RESOURCES = Path(__file__).resolve().parents[1] / "Sources/LabCore/Resources"
MODELS = ("XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD", "XYDNV400F")
CASES = ("normal", "inverted", "stuck", "silent", "reset", "reset-high")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(renode, case, path):
    resetting = case in ("reset", "reset-high")
    mode = "normal" if resetting else case
    for model in MODELS:
        shutil.copy(RESOURCES / (model + ".cs"), path)
    shutil.copy(RESOURCES / "SmartLockVoiceProbe.elf", path)
    platform = (RESOURCES / "SmartLockF401.repl").read_text() + f'''
voice: Lab.XYDNV400F @ sysbus
    scenario: "{mode}"
    Busy -> gpioPortC@4
gpioPortC:
    5 -> voice@0
'''
    (path / "test.repl").write_text(platform)
    commands = [f"include @{model}.cs" for model in MODELS]
    sample_ms = 60 if case == "reset-high" else 40
    pc4 = "sysbus ReadDoubleWord 0x40020810"
    commands += ['mach create "smartlock"', "machine LoadPlatformDescription @test.repl",
                 "sysbus LoadELF @SmartLockVoiceProbe.elf", "sysbus.cpu VectorTableOffset 0x08000000",
                 f'emulation RunFor "0.{sample_ms:03d}"', pc4]
    if resetting:
        # Abort during the second lead or just after the frame (idle high).
        commands += ["sysbus.voice Reset", pc4]
    commands += [f'emulation RunFor "0.{260-sample_ms:03d}"', pc4, "sysbus ReadDoubleWord 0x20000000",
                 "sysbus ReadDoubleWord 0x20000004", "sysbus ReadDoubleWord 0x20000018",
                 "sysbus ReadDoubleWord 0xE000ED04", "sysbus.voice Snapshot",
                 "sysbus.uart1Capture DrainBuffer", "quit"]
    result = subprocess.run([renode, "--disable-gui", "--console", "--plain", "-P", "-1"],
                            input="\n".join(commands) + "\n", text=True, cwd=path, timeout=180,
                            env={**os.environ, "XYD_SESSION_ROOT": str(path), "TMPDIR": str(path)},
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=True)
    log = result.stdout
    errors = [line for line in log.splitlines() if re.search(
        r"\[ERROR\]|\[WARNING\]|Error E|error executing|No such command|Bad parameters", line)
        and "Translation cache size" not in line]
    require(not errors, "\n".join(errors[:8]))
    words = [int(line, 16) for line in re.findall(r"^0x[\da-fA-F]+$", log, re.M)]
    require(len(words) == 6 + resetting, log[-1800:])
    *levels, status, sampled, tasks, icsr = words
    levels = [int(bool(level & 16)) for level in levels]
    uart = (path / "rx1.bin").read_bytes()
    snapshot = (path / "voice.bin").read_bytes()
    require(snapshot[:3] == bytes([1, levels[-1], 0]), f"snapshot header {snapshot[:3]!r}")
    events = list(struct.iter_unpack("<qBB", snapshot[3:]))
    expected = [(0, 0x12), (2, 0x80), (1, 0x12), (0, 0x34), (1, 0x34)]
    pins, code, samples, markers, tx = [1, 0], 0x400f, 2, 2, b"Start\nTask1\nTask2\n"
    if resetting:
        pins, expected = [1, 0, 0], expected[3:]
    elif mode == "inverted":
        pins, samples = [0, 1], 5
    elif mode == "stuck":
        pins, code, markers, tx = [1, 1], 0xe2, 0, b"Start\nTimeout\n"
        expected = expected[:2]
    elif mode == "silent":
        pins, code, samples, markers, tx = [0, 0], 0xe1, 0, 0, b"Start\nNoBusy\n"
        expected = [(3, 0x12)]
    actual = levels, status, sampled, tasks, uart, icsr & 511
    require(actual == (pins, code, samples, markers, tx, 0), f"firmware {actual!r}")
    require([(kind, cmd) for _, kind, cmd in events] == expected, f"events {events!r}")
    for time, kind, cmd in events:
        if kind == 0:
            start = time
        if kind == 1:
            require(abs(time - start - 80000000) <= 1000, f"duration {time-start}")
    print(f"{case} PC4={levels} SRAM={status:#x} UART={uart!r} events={events}", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--case", choices=CASES)
    args = parser.parse_args()
    for scenario in [args.case] if args.case else CASES:
        with tempfile.TemporaryDirectory(prefix="nv400f-") as directory:
            run(str(args.renode.resolve(strict=True)), scenario, Path(directory))
