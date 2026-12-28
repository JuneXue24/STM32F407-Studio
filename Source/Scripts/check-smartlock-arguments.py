#!/usr/bin/env python3
"""Reject incompatible probe settings before accessing Renode or loading an image."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile


CASES = [
    ("--eeprom-cut-ms 0", "1–1000"),
    ("--eeprom-cut-ms 1001", "1–1000"),
    ("--eeprom-cut-ms 1 --eeprom-cut-ms 2", "仅限指定一次"),
    ("--eeprom c04 --eeprom-cut-ms 1 sample.elf", "--eeprom-out"),
    ("--eeprom c04 --eeprom-cut-ms 1 --eeprom-out a.bin", "教学固件"),
    ("--eeprom c04 --eeprom-cut-ms 1 --eeprom-out a.bin --pc4-high sample.elf", "人工输入"),
    ("--nor w25q16 --nor-out", ".bin"),
    ("--nor w25q16 --nor-in input.bin", "空白介质"),
    ("--nor absent --nor-out a.bin", "对应型号"),
    ("--nor-out output.bin test.elf", "对应型号"),
    ("--nor-out a.bin --eeprom-out ./a.bin test.elf", "不同的输出文件"),
    ("--eeprom c04 --eeprom-out", ".bin"),
    ("--eeprom c04 --eeprom-in foo.txt", ".bin"),
    ("--eeprom c04 --eeprom-in foo.bin", "空白介质"),
    ("--eeprom c04 --eeprom-out a.bin --eeprom-out b.bin", "仅限指定一次"),
    ("--eeprom absent --eeprom-out a.bin", "对应型号"),
    ("--eeprom-in foo.bin sample.elf", "对应型号"),
    ("--signals", "--signals"),
    ("--signals unknown", "--signals"),
    ("--signals stopped example.hex", "--signals"),
    ("--signals continuous --voice normal", "--signals"),
    ("--observe-io --signals continuous", "--signals"),
    ("--signals continuous --signals stopped", "--signals"),
    ("--observe-io", "--observe-io"),
    ("--observe-io --voice normal", "--observe-io"),
    ("--observe-io --observe-io example.hex", "仅限单次"),
    ("--observe-io --lcd", "仅限单次"),
    ("--observe-tasks", "--observe-tasks"),
    ("--observe-tasks --observe-tasks example.axf", "仅限单次"),
    ("--observe-tasks --lcd", "仅限单次"),
    ("--voice", "--voice normal"),
    ("--voice off", "--voice normal"),
    ("--voice illegal", "--voice normal"),
    ("--voice normal --voice stuck", "--voice normal"),
    ("--pc4-high --voice silent", "不能混用"),
    ("--voice inverted --pc4-high sample.axf", "不能混用"),
    ("--lcd --voice normal", "--voice normal"),
    ("--voice normal --mg200 normal", "内置探针限选一种"),
    ("--voice stuck --nor absent", "内置探针限选一种"),
    ("--voice silent --key1", "仅用于带 --rc522"),
    ("--nor invalid", "--nor w25q16"),
    ("--keypad bad", "--keypad sweep"),
]


def main(helper):
    with tempfile.TemporaryDirectory() as directory:
        env = {key: value for key, value in os.environ.items() if not key.startswith("SMARTLOCK_")}
        # The nonexistent path makes accidental engine startup a different error.
        for flags, diagnostic in CASES:
            result = subprocess.run([helper, "--smartlock", "missing-renode", *flags.split()],
                                    cwd=directory, env=env, capture_output=True, text=True, timeout=15)
            if result.returncode != 1 or diagnostic not in result.stderr:
                raise ValueError(f"{flags}: exit {result.returncode}, {result.stderr!r}")
            print("PASS", flags)
        occupied = Path(directory) / "occupied.bin"
        occupied.write_bytes(b"keep")
        for option, diagnostic in [("--eeprom-in", "容量一致"), ("--eeprom-out", "未占用")]:
            result = subprocess.run([helper, "--smartlock", "missing-renode", "boot.elf",
                                     "--eeprom", "c02", option, occupied.name], cwd=directory,
                                    env=env, capture_output=True, text=True, timeout=15)
            if result.returncode != 1 or diagnostic not in result.stderr or occupied.read_bytes() != b"keep":
                raise ValueError(f"{option}: exit {result.returncode}, {result.stderr!r}")
            print("PASS", option, "preserved existing file")
        for mode, wrong_size in [("protected-c02", 512), ("protected", 256)]:
            seed = bytes([0xA5]) * wrong_size
            occupied.write_bytes(seed)
            result = subprocess.run([helper, "--smartlock", "missing-renode", "boot.elf", "--eeprom", mode,
                                     "--eeprom-in", occupied.name], cwd=directory,
                                    env=env, capture_output=True, text=True, timeout=15)
            if result.returncode != 1 or "容量一致" not in result.stderr or occupied.read_bytes() != seed:
                raise ValueError(f"{mode}: exit {result.returncode}, {result.stderr!r}")
            print("PASS", mode, "rejected wrong capacity without changing the input")
        occupied.unlink()
        existing = Path(directory) / "taken.csv"
        existing.write_bytes(b"preserve")
        for flags, name, diagnostic in [
            ("sample.hex", "new.csv", "导出复用记录需要"),
            ("--signals switching", "taken.csv", "未占用的 .csv"),
            ("sample.hex --observe-io", "output.txt", "未占用的 .csv"),
        ]:
            result = subprocess.run([helper, "--smartlock", "missing-renode", *flags.split()],
                                    cwd=directory, capture_output=True, text=True, timeout=15,
                                    env={**env, "SMARTLOCK_MUX_CSV": name})
            if result.returncode != 1 or diagnostic not in result.stderr:
                raise ValueError(f"mux export {flags}: {result.stderr!r}")
            if existing.read_bytes() != b"preserve" or list(Path(directory).iterdir()) != [existing]:
                raise ValueError("unexpected file creation or overwrite")
            print("PASS mux export rejected", flags, name)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: check-smartlock-arguments.py /path/to/stm32-lab-check")
    main(Path(sys.argv[1]).resolve(strict=True))
