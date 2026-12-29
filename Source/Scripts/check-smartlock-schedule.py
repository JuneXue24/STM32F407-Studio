#!/usr/bin/env python3
"""Collect the FRT1 switch ring from the instrumented F401 teaching build only."""
import argparse
import csv
import os
from pathlib import Path
import re
import shutil
import struct
import sys
import subprocess
import tempfile


SOURCE = Path(__file__).resolve().parents[1]
ASSETS = SOURCE / "Sources/LabCore/Resources"
MODELS = ("XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD", "XYDNV400F")
PRIORITIES = {"Start": 3, "First": 2, "Second": 1, "IDLE": 0}
REASONS = {"normal": 1, "inverted": 1, "silent": 2, "stuck": 3}
SAMPLES = 37
RING = 784


def build(kernel, root):
    subprocess.run(["bash", SOURCE / "Firmware/SmartLockRTOS/build.sh", kernel, root / "trace", "--trace"],
                   check=True)
    elf = root / "trace/teaching.elf"
    listing = subprocess.check_output(["arm-none-eabi-nm", "-S", elf], text=True)
    symbols = {}
    for name, size in (("studioRTOS", RING), ("lessonStats", 24)):
        match = re.findall(rf"^([0-9a-f]+) ([0-9a-f]+) B {name}$", listing, re.M)
        if len(match) != 1:
            raise ValueError(f"expected one {name} trace buffer")
        addr, length = (int(item, 16) for item in match[0])
        if length != size or addr % 4 or not 0x20000000 <= addr <= 0x20018000-size:
            raise ValueError("unexpected trace symbol outside F401 SRAM or wrong size")
        symbols[name] = addr
    return symbols


def check_diagnostics(log):
    # FreeRTOS ARM_CM3 port.c writes 255 for each. Renode implements four bits.
    seen = set()
    for line in log.splitlines():
        # Renode 1.17.1 on Apple Silicon reports this host limit before the CPU starts.
        # Keep it visible and reject duplicates, other limits and any trailing diagnostic.
        if sys.platform == "darwin" and "host_cache" not in seen and re.fullmatch(
                r"(?:\[[0-9:.]+\] )?\[WARNING\] Translation cache size 536870912 is larger than "
                r"maximum allowed 134217728\. It will be clamped to maximum", line):
            print(line, file=sys.stderr)
            seen.add("host_cache")
            continue
        match = re.fullmatch(r"(?:\[[0-9:.]+\] )?\[WARNING\] nvic: Trying to set the priority for "
                             r"interrupt (PendSV|SysTick) to 0xFF, but it should be maskable with 0xF0", line)
        if match and match[1] not in seen:
            seen.add(match[1])
        elif re.search(r"\[ERROR\]|\[WARNING\]|Error E|error executing|No such command|Bad parameters", line):
            raise ValueError(f"unexpected Renode diagnostic: {line}")


def collect(root, symbols, renode, mode):
    for model in MODELS:
        shutil.copy(ASSETS / (model + ".cs"), root)
    (root / "schedule.repl").write_text((ASSETS / "SmartLockF401.repl").read_text() + f"""
voice: Lab.XYDNV400F @ sysbus
    scenario: "{mode}"
    Busy -> gpioPortC@4
gpioPortC:
    5 -> voice@0
""")
    commands = ["logLevel 2"] + [f"include @{model}.cs" for model in MODELS]
    commands += ['mach create "schedule"', "machine LoadPlatformDescription @schedule.repl",
                 "sysbus LoadELF @trace/teaching.elf", "sysbus.cpu VectorTableOffset 0x08000000"]
    for _ in range(SAMPLES):
        commands += ['emulation RunFor "0.004"', f"sysbus ReadBytes {symbols['studioRTOS']:#x} {RING}"]
    commands += [f"sysbus ReadBytes {symbols['lessonStats']:#x} 24", "sysbus ReadDoubleWord 0xE000ED04"]
    (root / "schedule.resc").write_text("\n".join(commands)+"\n")
    result = subprocess.run([renode, "--disable-gui", "--console", "--plain", "-P", "-1"],
                            cwd=root, input="include @schedule.resc\nquit\n", text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=True, timeout=360,
                            env={**os.environ, "XYD_SESSION_ROOT": str(root), "TMPDIR": str(root)})
    log = result.stdout
    check_diagnostics(log)
    values = [int(n, 16) for n in re.findall(r"^0x[0-9a-fA-F]+$", log, re.M)]
    arrays = re.findall(r"^\[\s*\n((?:0x[\da-fA-F]{2},\s*)+)\]$", log, re.M)
    if len(values) != 1 or values[0] & 511 or len(arrays) != SAMPLES+1:
        raise ValueError(f"{len(arrays)} buffers, {len(values)} CPU samples, expected {SAMPLES+1} and one idle CPU")
    return [bytes(int(x, 16) for x in re.findall(r"0x[\da-fA-F]{2}", body)) for body in arrays]


def decode(samples, stats, mode):
    if len(samples) != SAMPLES or len(stats) != 24:
        raise ValueError("missing snapshots")
    records, tasks = [], {}
    for index, raw in enumerate(samples, 1):
        if len(raw) != RING:
            raise ValueError("wrong FRT1 buffer size")
        magic, hz, count, writing = struct.unpack_from("<4I", raw)
        if magic != 0x31545246 or hz != 5000 or writing or not 0 < count < 0xffffffff:
            raise ValueError(f"invalid, saturated or in-progress FRT1 sample {index}")
        if not len(records) <= count <= len(records)+32:
            raise ValueError("switch records missing or counter moved backwards")
        for seq in range(max(1, count-31), count+1):
            tick, tcb, priority, text = struct.unpack_from("<III12s", raw, 16+24*((seq-1)%32))
            name = text.rstrip(b"\x00").decode("ascii")
            if (PRIORITIES.get(name) != priority or tcb % 4 or not 0x20000000 <= tcb < 0x20018000
                    or tick > index * 20 or tasks.setdefault(name, tcb) != tcb):
                raise ValueError(f"invalid task identity, priority or tick at switch {seq}")
            item = (seq, tick, name, priority)
            if seq <= len(records):
                if records[seq-1] != item:
                    raise ValueError("overlapping snapshots disagree")
            else:
                if records and tick < records[-1][1]:
                    raise ValueError("time moved backwards")
                records.append(item)
    reason, start, first, second, sent, taken = struct.unpack("<6I", stats)
    success = REASONS[mode] == 1
    expected = set(PRIORITIES) if success else {"Start", "IDLE"}
    if (reason != REASONS[mode] or set(tasks) != expected or len(set(tasks.values())) != len(tasks)
            or records[0][2] != "Start" or records[-1][2] != "IDLE"
            or not 0 < start < 256 or (sent, taken) != (int(success), int(success))):
        raise ValueError("task set, completion reason, notification or stack evidence mismatch")
    if success:
        names = [r[2] for r in records]
        if names.index("First") >= names.index("Second") or not (0 < first < 256 and 0 < second < 256):
            raise ValueError("follow-up task order or minimum unused stack words invalid")
    elif first or second:
        raise ValueError("stack value recorded for a task that never ran")
    return records, (start, first, second)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    parser.add_argument("kernel", type=Path)
    parser.add_argument("--case", choices=REASONS)
    parser.add_argument("--csv", type=Path, help="new file for switch sequence, tick, task and priority")
    args = parser.parse_args()
    if args.csv and args.csv.exists():
        parser.error("choose a new output file")
    rows = []
    with tempfile.TemporaryDirectory(prefix="smart-schedule-") as temp:
        root = Path(temp)
        symbols = build(args.kernel.resolve(strict=True), root)
        for mode in [args.case] if args.case else REASONS:
            buffers = collect(root, symbols, args.renode.resolve(strict=True), mode)
            records, stack = decode(buffers[:-1], buffers[-1], mode)
            rows.extend((mode, *item) for item in records)
            print(f"PASS {mode} · {len(records)} switches · minimum unused stack words {stack}", flush=True)
    if args.csv:
        with args.csv.open("x", newline="", encoding="utf-8") as stream:
            writer = csv.writer(stream)
            writer.writerow(("mode", "sequence", "tick_5000hz", "task", "priority"))
            writer.writerows(rows)


if __name__ == "__main__":
    main()
