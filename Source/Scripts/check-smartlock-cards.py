#!/usr/bin/env python3
"""Run the isolated virtual deck with a dedicated F401 firmware and inspect SPI3 activity."""
import argparse
import csv
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile


SOURCE = Path(__file__).resolve().parents[1]
ASSETS = SOURCE / "Sources/LabCore/Resources"
FIXTURES = SOURCE / "Tests/Fixtures/SmartLock"
MODELS = ("XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD", "XYDMFRC522", "XYDCardLesson")
DECK = {"-": 0, "A": 0x12345678, "B": 0x20261228, "C": 0x40711889}
TAGS = ("cs_low", "cs_high", "address", "read", "write", "place")
REG = "sysbus.spi3.rfid"


def build(root):
    (root / "layout.ld").write_text("SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }\n")
    subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-Os", "-ffreestanding",
                    "-Wall", "-Wextra", "-Werror", "-nostdlib", "-ffunction-sections",
                    "-Wl,--gc-sections,-T,layout.ld,-e,reset,-z,max-page-size=256",
                    FIXTURES / "CardLesson.c", "-o", "cards.elf"], cwd=root, check=True)


def execute(root, renode, sequence):
    for model in MODELS:
        shutil.copy((FIXTURES if model == "XYDCardLesson" else ASSETS) / (model + ".cs"), root)
    (root / "cards.repl").write_text((ASSETS / "SmartLockF401.repl").read_text() + """
rfid: Lab.XYDCardLesson @ spi3
gpioPortA:
    15 -> rfid@0
gpioPortD:
    2 -> rfid@1
""")
    commands = ["logLevel 2"] + [f"include @{model}.cs" for model in MODELS]
    commands += ['mach create "cards"', "machine LoadPlatformDescription @cards.repl",
                 "sysbus LoadELF @cards.elf", "sysbus.cpu VectorTableOffset 0x08000000",
                 'emulation RunFor "0.001"']
    for step, slot in enumerate(sequence, 1):
        commands += [f"{REG} Place {'-ABC'.index(slot)}", f"sysbus WriteDoubleWord 0x20000020 {step}",
                     'emulation RunFor "0.005"', "sysbus ReadDoubleWord 0x20000024",
                     "sysbus ReadDoubleWord 0x20000000", "sysbus ReadDoubleWord 0x20000004",
                     "sysbus ReadDoubleWord 0x20000018", "sysbus ReadDoubleWord 0xE000ED04"]
    commands.append(REG + " Save")
    (root / "cards.resc").write_text("\n".join(commands) + "\n")
    result = subprocess.run([renode, "--disable-gui", "--console", "--plain", "-P", "-1"],
                            cwd=root, input="include @cards.resc\nquit\n", text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=True, timeout=360,
                            env={**os.environ, "XYD_SESSION_ROOT": str(root), "TMPDIR": str(root)})
    log = result.stdout
    errors = [line for line in log.splitlines() if re.search(
        r"\[ERROR\]|\[WARNING\]|Error E|error executing|No such command|Bad parameters", line)
        and "Translation cache size" not in line]
    words = [int(word, 16) for word in re.findall(r"^0x[\da-fA-F]+$", log, re.M)]
    if errors or len(words) != 5 * len(sequence):
        raise ValueError(f"Renode error: {errors[:5]} {log[-1300:]}")
    return words


def check_cpu(sequence, words):
    if len(words) != 5 * len(sequence):
        raise ValueError("wrong count of CPU samples")
    previous = "-"
    expected_tags = [2, 4]
    for i, slot in enumerate(sequence):
        found = slot != "-" and slot != previous
        ack, code, uid, polls, exception = words[i*5:i*5+5]
        expected = (i+1, 0x522, DECK[slot], 4) if found else (i+1, 1, 0, 1)
        if (ack, code, uid, polls) != expected or exception & 511:
            raise ValueError(f"step {i+1}: unexpected CPU sample {words[i*5:i*5+5]}, expected {expected}")
        expected_tags.extend([6, 8, 9, 10, 11, 10, 18, 12] if found else [6, 12])
        previous = slot
    return expected_tags


def unpack(raw, fmt):
    width = struct.calcsize(fmt)
    if not raw or len(raw) % width or len(raw) > 65536 * width:
        raise ValueError("invalid trace length")
    rows = list(struct.iter_unpack(fmt, raw))
    if any(a[0] > b[0] for a, b in zip(rows, rows[1:])):
        raise ValueError("event time moved backwards")
    return rows


def register_plan(sequence):
    """Independent expected register visits. Positive means read, negative means write."""
    def load(n):
        return [-1, -4, -10] + [-9] * n + [10]

    def exchange(n, reply):
        result = load(n) + [-13, -1, 4, -13, 4]
        if reply:
            result += [10, 6, 12] + [9] * reply + [10]
        return result

    def crc(n):
        return load(n) + [-5, -1, 5, 0x22, 0x21]

    segments = [[-0x11, -0x2a, -0x14]]
    previous = "-"
    for slot in sequence:
        if slot == "-" or slot == previous:
            segments.append(exchange(1, 0))
        else:
            segments.append(exchange(1, 2) + exchange(2, 5) + crc(7) +
                            exchange(9, 3) + crc(2) + exchange(4, 0))
        previous = slot
    return segments


def check_trace(sequence, expected_tags, report, spi):
    if len(report) < 16 or report[:4] != bytes([1, 0, 1, 3]):
        raise ValueError("invalid reader status")
    reads, writes, ignored = struct.unpack_from("<III", report, 4)
    events = unpack(report[16:], "<IB")
    if [tag for _, tag in events] != expected_tags or ignored:
        raise ValueError(f"unexpected protocol events or ignored bytes: {events[:15]}, {ignored}")
    rows = unpack(spi, "<IBB")
    seen, read, write, pending = "", 0, 0, []
    segments = [[]]
    # Boot drives PA15 high before touching SPI3. The initial low-to-high pulse
    # has no bytes. Keep it in the CSV but never count it as a register access.
    start = 2 if rows[:2] == [(0, 0, 0), (0, 1, 0)] else 0
    for us, tag, info in rows[start:]:
        if tag == 5:
            if pending or info > 3:
                raise ValueError("invalid placement or card movement during CS")
            if us != 1000 + 5000 * len(seen):
                raise ValueError("wrong placement time")
            segments.append([])
            seen += "-ABC"[info]
            continue
        pending.append((tag, info))
        if tag == 1:
            if (len(pending) != 4 or pending[0] != (0, 0) or pending[1][0] != 2
                    or pending[2][0] not in (3, 4) or pending[1][1] != pending[2][1]
                    or pending[1][1] > 63 or info):
                raise ValueError(f"invalid SPI register transaction at {us} us")
            segments[-1].append(pending[2][1] if pending[2][0] == 3 else -pending[2][1])
            read += pending[2][0] == 3
            write += pending[2][0] == 4
            pending.clear()
    if segments != register_plan(sequence):
        raise ValueError("unexpected register sequence or transfer direction")
    if pending or seen != sequence or (read, write) != (reads, writes) or min(read, write) == 0:
        raise ValueError("SPI trace incomplete or inconsistent with model totals")
    return rows, reads, writes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--slots", default="-AA-BCCA-", help="1–32 scans: A, B or C, '-' removes the card")
    parser.add_argument("--csv", type=Path, help="new file for SPI3 register timing without payloads")
    args = parser.parse_args()
    if not re.fullmatch("[-ABC]{1,32}", args.slots):
        parser.error("expected 1–32 slots from -ABC")
    if args.csv and args.csv.exists():
        parser.error("choose a new output path")
    with tempfile.TemporaryDirectory(prefix="smart-cards-") as temp:
        root = Path(temp)
        build(root)
        words = execute(root, args.renode.resolve(strict=True), args.slots)
        expected = check_cpu(args.slots, words)
        rows, reads, writes = check_trace(args.slots, expected, (root / "rfid.bin").read_bytes(),
                                         (root / "spi-lesson.bin").read_bytes())
        if args.csv:
            with args.csv.open("x", newline="", encoding="utf-8") as stream:
                writer = csv.writer(stream)
                writer.writerow(("time_us", "event", "register_or_slot"))
                writer.writerows((us, TAGS[tag], info) for us, tag, info in rows)
        for i, slot in enumerate(args.slots):
            result = "selected" if words[i*5+1] == 0x522 else "no response"
            print(f"PASS {i+1} · {slot} · {result}")
        print(f"PASS SPI3 · {reads} reads, {writes} writes, {len(rows)} events")


if __name__ == "__main__":
    main()
