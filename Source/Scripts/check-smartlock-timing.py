#!/usr/bin/env python3
"""Drive synthetic PC5 edges from the Renode monitor. No guest application."""
import argparse
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile


ASSETS = Path(__file__).resolve().parents[1] / "Sources/LabCore/Resources"
MODELS = ("XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD", "XYDNV400F")
PC4 = "sysbus ReadDoubleWord 0x40020810"


class Sequence:
    def __init__(self):
        self.commands = [f"include @{name}.cs" for name in MODELS] + [
            'mach create "smartlock"', "machine LoadPlatformDescription @test.repl",
            # Only the monitor drives PC5. Keep a valid vector and WFI stub,
            # but do not schedule an idle guest thread at every RunFor edge.
            "sysbus.cpu IsHalted true",
            "sysbus WriteDoubleWord 0x08000000 0x20018000",
            "sysbus WriteDoubleWord 0x08000004 0x08000009",
            "sysbus WriteDoubleWord 0x08000008 0xE7FDBF30",
            "sysbus.cpu VectorTableOffset 0x08000000",
            "sysbus.cpu SP 0x20018000", "sysbus.cpu PC 0x08000009",
            "sysbus WriteDoubleWord 0x40020800 0x400",
            'sysbus.trace Arm "37:8192:0:0:37:0:0:2000000000:50"',
        ]
        self.us = 0
        self.edges = []
        self.events = []
        self.feedback = []
        self.edge(True)

    def wait(self, us):
        self.commands.append(f'emulation RunFor "0.{us:06d}"')
        self.us += us

    def edge(self, high):
        self.commands.append("sysbus WriteDoubleWord 0x40020818 " + ("0x20" if high else "0x200000"))
        self.edges.append((self.us * 1000, 37, int(high)))

    def transmit(self, byte, lead=15000, short=400, long=1200, broken=None, count=8):
        self.wait(1000)
        self.edge(False)
        self.wait(lead)
        self.edge(True)
        for i in range(count):
            high, low = (long, short) if byte & (1 << i) else (short, long)
            if broken and i == 6:
                high, low = broken
            self.wait(high)
            self.edge(False)
            self.wait(low)
            self.edge(True)

    def sample(self, busy):
        self.commands.append(PC4)
        self.feedback.append(int(busy))

    def frame(self, byte, valid, lead=15000, short=400, long=1200, broken=None, count=8):
        self.transmit(byte, lead, short, long, broken, count)
        self.sample(valid)
        if valid:
            self.events.extend([(self.us * 1000, 0, byte), (self.us * 1000 + 80_000_000, 1, byte)])
        self.wait(81000)
        self.sample(False)

    def busy_boundary(self, offset):
        # The second frame starts while busy. Only its final rising edge
        # determines acceptance. RunFor must finish before that GPIO write.
        if offset not in (-1, 0, 1):
            raise ValueError("expected -1, 0 or 1 microsecond")
        self.transmit(0x12)
        self.sample(True)
        deadline = self.us + 80000
        self.events.append((self.us * 1000, 0, 0x12))
        self.wait(80000 + offset - 28800)  # Includes transmit's 1 ms idle gap.
        self.transmit(0x34)
        if self.us != deadline + offset:
            raise ValueError("unexpected second frame timing")
        self.sample(True)
        finish = (deadline * 1000, 1, 0x12)
        if offset == -1:
            self.events.extend([(self.us * 1000, 2, 0x34), finish])
        else:
            self.events.extend([finish, (self.us * 1000, 0, 0x34), (self.us * 1000 + 80_000_000, 1, 0x34)])
            self.wait(79999)
            self.sample(True)
        # The snapshot checks the exact finish time. Also sample PC4 after 1 ms.
        self.wait(1000)
        self.sample(False)

    def verify(self, root, log):
        errors = [line for line in log.splitlines()
                  if re.search(r"\[ERROR\]|\[WARNING\]|No such command|Bad parameters|error executing", line)
                  and "Translation cache size" not in line]
        trace = (root / "trace.bin").read_bytes()
        if (struct.unpack_from("<i", trace)[0] != 1 or struct.unpack_from("<q", trace, 32)[0]
                or struct.unpack_from("<ii", trace, 48) != (0, len(self.edges))):
            raise ValueError("unexpected GPIO trace count or loss")
        measured = list(struct.iter_unpack("<qii", trace[56 + 264 * 4:]))
        if measured != self.edges:
            difference = next(((actual, target) for actual, target in zip(measured, self.edges)
                               if actual != target), (len(measured), len(self.edges)))
            raise ValueError(f"PC5 timing mismatch {difference}")
        levels = [int(text, 16) >> 4 & 1 for text in re.findall(r"^0x[0-9A-Fa-f]+$", log, re.M)]
        if levels != self.feedback:
            raise ValueError(f"PC4 {levels} != {self.feedback}")
        data = (root / "voice.bin").read_bytes()
        events = list(struct.iter_unpack("<qBB", data[3:]))
        if data[:3] != bytes((1, 0, 0)) or events != self.events:
            raise ValueError(f"NV400F {events} != {self.events}")
        if errors:
            raise ValueError(f"signal data matched but monitor reported {errors[:3]}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    args = parser.parse_args()
    seq = Sequence()
    seq.frame(0xA5, True, 4000, 300, 900)
    seq.frame(0x5A, True, 25000, 500, 1500)
    for lead in (3999, 25001):
        seq.frame(0x12, False, lead=lead)
    for short in (299, 501):
        seq.frame(0x12, False, short=short)
    for long in (899, 1501):
        seq.frame(0x12, False, long=long)
    for pair in ((400, 400), (1200, 1200)):
        seq.frame(0x12, False, broken=pair)
    seq.frame(0x12, False, count=7)
    seq.frame(0x00, True)
    seq.frame(0xFF, True)
    for offset in (-1, 0, 1):
        seq.busy_boundary(offset)
    seq.commands += ["sysbus.trace Stop", "sysbus.trace Snapshot 0", "sysbus.voice Snapshot"]
    with tempfile.TemporaryDirectory(prefix="studio-pc5-") as temp:
        root = Path(temp)
        for model in MODELS:
            shutil.copy(ASSETS / (model + ".cs"), root)
        platform = (ASSETS / "SmartLockF401.repl").read_text() + """
voice: Lab.XYDNV400F @ sysbus
    scenario: "normal"
    Busy -> gpioPortC@4
gpioPortC:
    5 -> voice@0
"""
        (root / "test.repl").write_text(platform)
        (root / "timing.resc").write_text("logLevel 2\n" + "\n".join(seq.commands) + "\n")
        result = subprocess.run([args.renode.resolve(strict=True), "--disable-gui", "--console", "--plain", "-P", "-1"],
                                input="include @timing.resc\nquit\n", cwd=root, text=True, check=True,
                                env={**os.environ, "XYD_SESSION_ROOT": temp, "TMPDIR": temp},
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=360)
        seq.verify(root, result.stdout)
        print(f"PASS {len(seq.edges)} PC5 edges, {len(seq.feedback)} PC4 samples, "
              f"{sum(kind == 0 for _, kind, _ in seq.events)} accepted, "
              "9 malformed or incomplete frames ignored, BUSY boundary -1/0/+1 us")


if __name__ == "__main__":
    main()
