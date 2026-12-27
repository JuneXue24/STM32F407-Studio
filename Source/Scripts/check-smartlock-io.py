#!/usr/bin/env python3
"""Compile an isolated F401 guest and compare Studio cold boots with observation off/on."""
import argparse
import csv
import re
import os
from pathlib import Path
import subprocess
import tempfile


SOURCE = Path(__file__).resolve().parents[1] / "Tests/Fixtures/SmartLock/Signals.S"
OBSERVED = [
    "内部通道 · 1000 ms 末态 · 未模拟引脚选路或外接设备",
    "TIM3 CH1 · CEN=1 CCxE=1 · PWM1 · PSC=83 ARR=999 CCR=250",
    "TIM2 CH2 · CEN=1 CCxE=1 · PWM1 · PSC=83 ARR=999 CCR=750",
    "USART2 TX · 本次累计 4 字节",
    "全程统计 · TIM3 CH1 边沿 2001 次，高 250000000 ns",
    "全程统计 · TIM2 CH2 边沿 2001 次，高 750000000 ns",
    "两路同时为高 · 累计 250000000 ns",
    "PB4 末态 · MODER=2 AFRL=0 · TIM3 CH1 需要 AF2 · 复用不匹配",
    "PB3 末态 · MODER=2 AFRL=0 · TIM2 CH2 需要 AF1 · 复用不匹配",
]
STOPPED = [
    OBSERVED[0],
    "TIM3 CH1 · CEN=0 CCxE=0 · PWM1 · PSC=83 ARR=999 CCR=0",
    "TIM2 CH2 · CEN=0 CCxE=0 · PWM1 · PSC=83 ARR=999 CCR=0",
    OBSERVED[3],
    "全程统计 · TIM3 CH1 边沿 4 次，高 250000 ns",
    "全程统计 · TIM2 CH2 边沿 4 次，高 750000 ns",
    "两路同时为高 · 累计 250000 ns",
    *OBSERVED[-2:],
]
MATCHED = [
    *OBSERVED[:-2],
    "PB4 末态 · MODER=2 AFRL=2 · TIM3 CH1 需要 AF2 · 复用匹配",
    "PB3 末态 · MODER=2 AFRL=1 · TIM2 CH2 需要 AF1 · 复用匹配",
]
GPIO = [
    *OBSERVED[:-2],
    "PB4 末态 · MODER=1 AFRL=2 · TIM3 CH1 需要 AF2 · 未启用复用",
    "PB3 末态 · MODER=1 AFRL=1 · TIM2 CH2 需要 AF1 · 未启用复用",
]
MISMATCH = [
    *OBSERVED[:-2],
    "PB4 末态 · MODER=2 AFRL=5 · TIM3 CH1 需要 AF2 · 复用不匹配",
    MATCHED[-1],
]

# This guest changes PB4 and PB3 only after the first pause, on manual PC4.
AFTER_PC4 = [
    OBSERVED[0].replace("1000 ms", "1050 ms"),
    *OBSERVED[1:4],
    "全程统计 · TIM3 CH1 边沿 2101 次，高 262500000 ns",
    "全程统计 · TIM2 CH2 边沿 2101 次，高 787500000 ns",
    "两路同时为高 · 累计 262500000 ns",
    MATCHED[-2], GPIO[-1],
]


def trace(match4=0, high4=0, match3=0, high3=0, events=()):
    return [
        f"复用变化共 {len(events)} 次 · 按写入顺序",
        f"PB4 匹配 {match4} ns · 其中 TIM3 CH1 为高 {high4} ns",
        f"PB3 匹配 {match3} ns · 其中 TIM2 CH2 为高 {high3} ns",
        *(f"复用变化 +{ns} ns · PB4 MODER={m4} AFRL={a4} · PB3 MODER={m3} AFRL={a3}"
          for ns, m4, a4, m3, a3 in events),
    ]


BOTH = (0, 2, 2, 2, 1)
SWITCHING = MATCHED + trace(998000000, 249500000, 999000000, 749250000, [
    BOTH, (1000000, 2, 5, 2, 1), (2000000, 2, 5, 1, 1),
    (3000000, 2, 5, 2, 1), (3000000, 2, 2, 2, 1),
])
# Same final state and totals as switching. The initial five events are
# outside the retained window and cannot be used to reconstruct the totals.
BURST = MATCHED + ["复用变化共 37 次 · 仅列最近 32 次，统计覆盖全程"] + SWITCHING[10:12] + SWITCHING[-2:] * 16
OBSERVED += trace()
STOPPED += trace()
MATCHED += trace(1000000000, 250000000, 1000000000, 750000000, [BOTH])
GPIO += trace(events=[BOTH, (0, 1, 2, 1, 1)])
MISMATCH += trace(0, 0, 1000000000, 750000000, [(0, 2, 5, 2, 1)])
# The PC4 polling loop resumes one 100 us virtual quantum into a 250 us
# TIM3 pulse. The two writes share a timestamp and add no PB3 matched time.
POLL_NS = 1_000_100_000
AFTER_PC4 += trace(49_900_000, 12_400_000, 0, 0, [(POLL_NS, 2, 2, 2, 1), (POLL_NS, 2, 2, 1, 1)])


def compare(baseline, observed, expected=OBSERVED):
    lines = [line.rstrip() for line in baseline.splitlines()]
    after = [line.rstrip() for line in observed.splitlines()]
    if any(line.startswith(("内部通道", "USART2 TX", "TIM3 CH", "TIM2 CH", "全程统计", "两路同时为高", "PB4 末态", "PB3 末态", "复用变化", "PB4 匹配", "PB3 匹配")) for line in lines):
        raise ValueError("unexpected observation in default mode")
    if not all(item in lines for item in ("PASS 两份固件的 Flash 镜像一致", "USART1 TX 0 B ·", "USART6 TX 0 B ·")):
        raise ValueError("image equivalence or serial isolation failed")
    if "[WARNING]" in baseline or not any(line.startswith("1000 ms ") and line.endswith("异常号 0") for line in lines):
        raise ValueError("unexpected warning or CPU state")
    if expected == AFTER_PC4:
        samples = [line for line in lines if line.startswith(("1000 ms ", "1050 ms "))]
        if (len(samples) != 2 or not samples[0].startswith("1000 ms ") or " · PC4 0 · " not in samples[0]
                or not samples[1].startswith("1050 ms ") or " · PC4 1 · " not in samples[1]
                or not samples[1].endswith("异常号 0")):
            raise ValueError("missing PC4 transition or invalid final CPU state")
    if expected[0] not in after:
        raise ValueError("missing observation")
    index = after.index(expected[0])
    end = index + len(expected)
    if after[index:end] != expected or after[:index] + after[end:] != lines:
        raise ValueError(f"unexpected observations or changed boot output: {after[index:end]}")


def check_csv(path, expected):
    """Reconstruct the expected rows from the independent probe fixtures."""
    rows = [["record", "sequence", "time_ns", "pb4_moder", "pb4_afrl", "pb4_matched",
             "pb3_moder", "pb3_afrl", "pb3_matched", "total_changes", "retained_changes",
             "omitted_changes", "truncated", "pb4_matched_ns", "tim3_ch1_high_while_matched_ns",
             "pb3_matched_ns", "tim2_ch2_high_while_matched_ns"]]

    def pins(line):
        matches = re.findall(r"MODER=(\d+) AFRL=(\d+)", line)
        assert len(matches) == 2
        values = []
        for (mode, af), target in zip(matches, ("2", "1")):
            values.extend([mode, af, "1" if (mode, af) == ("2", target) else "0"])
        return values

    total = int(expected[9].split()[1])
    events = expected[12:]
    omitted = total - len(events)
    for index, event in enumerate(events, omitted + 1):
        rows.append(["change", str(index), event.split()[1].lstrip("+"), *pins(event), *([""] * 8)])
    duration = int(expected[0].split()[2]) * 1_000_000
    times = [value for line in expected[10:12] for value in re.findall(r"(\d+) ns", line)]
    rows.append(["summary", "", str(duration), *pins(expected[7] + expected[8]), str(total),
                 str(len(events)), str(omitted), str(int(omitted > 0)), *times])
    with path.open(encoding="utf-8", newline="") as stream:
        if list(csv.reader(stream, strict=True)) != rows:
            raise ValueError("unexpected mux CSV contents, event order or totals")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--timeline", action="store_true",
                        help="also check all nine CSV exports with the offline page parser (Node 18+)")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="studio-io-") as directory:
        root = Path(directory)
        elf, ihex = root / "Signals.elf", root / "Signals.hex"
        command = [args.helper.resolve(strict=True), "--smartlock", args.renode.resolve(strict=True), elf, ihex]
        env = {key: value for key, value in os.environ.items() if not key.startswith("SMARTLOCK_")}

        def boot(*flags, export=None):
            settings = env if export is None else {**env, "SMARTLOCK_MUX_CSV": str(export)}
            return subprocess.run([*command, *flags], check=True, cwd=root, timeout=600,
                                  env=settings, text=True, stdout=subprocess.PIPE).stdout

        def check_run(case, expected, *flags):
            path = root / (case + ".csv")
            compare(boot(*flags), boot(*flags, "--observe-io", export=path), expected)
            check_csv(path, expected)

        for case, defines, expected in (
            ("continuous", [], OBSERVED), ("early stop", ["-DSTOP_EARLY"], STOPPED),
            ("matched", ["-DMUX_MATCHED"], MATCHED), ("GPIO", ["-DMUX_GPIO"], GPIO),
            ("mismatch", ["-DMUX_MISMATCH"], MISMATCH),
            ("switching", ["-DMUX_SWITCH"], SWITCHING),
            ("history overflow", ["-DMUX_SWITCH", "-DMUX_BURST"], BURST),
            ("waiting for PC4", ["-DMUX_AFTER_PC4"], OBSERVED),
        ):
            subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-nostdlib", *defines,
                            "-Wl,-Ttext=0x08000000,-e,reset,-z,max-page-size=256", SOURCE, "-o", elf],
                           check=True, cwd=root, timeout=60)
            subprocess.run(["arm-none-eabi-objcopy", "-O", "ihex", elf, ihex], check=True, cwd=root, timeout=60)
            check_run(case, expected)
            print(f"PASS synthetic F401 · {case} · TIM3/2 activity · GPIOB CSV · USART2 TX 4 · unchanged boot report", flush=True)
            if "-DMUX_AFTER_PC4" in defines:
                check_run("manual", AFTER_PC4, "--pc4-high")
                print("PASS manual PC4 · PB4 AF2 and PB3 output sampled together at 1050 ms", flush=True)

        if args.timeline:
            test = Path(__file__).resolve().parents[1] / "Tests/Headless/smartlock-startup.test.js"
            subprocess.run(["node", test], check=True, timeout=60, cwd=root,
                           env={**env, "SMARTLOCK_TRACE_DIR": str(root)})


if __name__ == "__main__":
    main()
