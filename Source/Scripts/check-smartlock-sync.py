#!/usr/bin/env python3
"""Verify task synchronization in the isolated --sync fixture via the normal SmartLock CLI."""
import argparse
import csv
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile


BUILD = Path(__file__).resolve().parents[1] / "Firmware/SmartLockRTOS/build.sh"
# (actor, current priority, peer state, value, event). Peer states are from eTaskGetState.
EXPECTED = [
    (2, 3, 1, 0, "wait_queue"),
    (1, 1, 2, 0, "mutex_owned"),
    (2, 3, 1, 42, "received"),
    (1, 3, 2, 0, "priority_inherited"),
    (2, 3, 1, 0, "mutex_acquired"),
    (1, 1, 2, 0, "priority_restored"),
    (2, 3, 1, 4, "event_received"),
    (1, 1, 2, 0, "event_cleared"),
    (2, 3, 1, 0, "semaphore_taken"),
    (1, 1, 2, 0, "queue_empty"),
    (2, 3, 3, 5, "receive_timeout"),
]
TASKS = {1: "Produce", 2: "Consume"}
STATES = {1: "ready", 2: "blocked", 3: "suspended"}


def check(log):
    if log.splitlines().count("PASS 两份固件的 Flash 镜像一致") != 1:
        raise ValueError("ELF and HEX not checked")
    samples = [line for line in log.splitlines() if re.match(r"^\d+ ms · PC ", line)]
    if len(samples) != 1 or not re.fullmatch(r"1000 ms .* HCLK 84000 kHz .* SysTick LOAD 16799 · 异常号 0", samples[0]):
        raise ValueError("missing or invalid final CPU sample")
    for line in log.splitlines():
        if "[ERROR]" in line or ("[WARNING]" in line and not re.search(
                r"nvic: Trying to set the priority for interrupt (PendSV|SysTick) "
                r"to 0xFF, but it should be maskable with 0xF0$", line)):
            raise ValueError("unexpected simulation diagnostic")
    serial = re.findall(r"^USART1 TX (\d+) B · (.*)$", log, re.M)
    if len(serial) != 1 or int(serial[0][0]) != len(EXPECTED)*7:
        raise ValueError("incomplete synchronization records")
    raw = bytes.fromhex(serial[0][1])
    if len(raw) != len(EXPECTED)*7:
        raise ValueError("wrong synchronization record size")
    rows = []
    for i, (seq, actor, priority, state, tick, value) in enumerate(struct.iter_unpack("<BBBBHB", raw)):
        if seq != i+1 or (actor, priority, state, value) != EXPECTED[i][:4]:
            raise ValueError(f"event {i+1} does not match expected priority, peer or value")
        if rows and tick < rows[-1][1]:
            raise ValueError("tick moved backwards")
        rows.append((seq, tick, TASKS[actor], priority, STATES[state], EXPECTED[i][4], value))
    if rows[4][1]-rows[3][1] < 2 or rows[-1][1]-rows[8][1] < 5:
        raise ValueError("mutex wait or queue timeout was shorter than requested")
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    parser.add_argument("kernel", type=Path)
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    if args.csv and args.csv.exists():
        parser.error("choose a new output file")
    env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTLOCK_")}
    with tempfile.TemporaryDirectory(prefix="smart-sync-") as temp:
        out = Path(temp) / "sync"
        subprocess.run(["bash", BUILD, args.kernel.resolve(strict=True), out, "--sync"], check=True, env=env)
        result = subprocess.run([args.helper.resolve(strict=True), "--smartlock", args.renode.resolve(strict=True),
                                 out / "teaching.elf", out / "teaching.hex"], cwd=temp, env=env, capture_output=True,
                                text=True, timeout=600, check=True)
        rows = check(result.stdout)
    if args.csv:
        with args.csv.open("x", newline="", encoding="utf-8") as stream:
            writer = csv.writer(stream)
            writer.writerow(("sequence", "tick_5000hz", "task", "priority", "peer", "event", "value"))
            writer.writerows(rows)
    for row in rows:
        print(" · ".join(map(str, row)))
    print("PASS queue, priority inheritance, event group, semaphore and five-tick timeout")


if __name__ == "__main__":
    main()
