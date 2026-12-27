#!/usr/bin/env python3
"""Reject incompatible probe settings before accessing Renode or loading an image."""
from pathlib import Path
import subprocess
import sys
import tempfile


CASES = [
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
        # The nonexistent path makes accidental engine startup a different error.
        for flags, diagnostic in CASES:
            result = subprocess.run([helper, "--smartlock", "missing-renode", *flags.split()],
                                    cwd=directory, capture_output=True, text=True, timeout=15)
            if result.returncode != 1 or diagnostic not in result.stderr:
                raise ValueError(f"{flags}: exit {result.returncode}, {result.stderr!r}")
            print("PASS", flags)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: check-smartlock-arguments.py /path/to/stm32-lab-check")
    main(Path(sys.argv[1]).resolve(strict=True))
