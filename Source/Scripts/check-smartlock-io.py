#!/usr/bin/env python3
"""Compile an isolated F401 guest and compare Studio cold boots with observation off/on."""
import argparse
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


def compare(baseline, observed, expected=OBSERVED):
    lines = [line.rstrip() for line in baseline.splitlines()]
    after = [line.rstrip() for line in observed.splitlines()]
    if any(line.startswith(("内部通道", "USART2 TX", "TIM3 CH", "TIM2 CH", "全程统计", "两路同时为高", "PB4 末态", "PB3 末态")) for line in lines):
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
        raise ValueError("unexpected channels, byte count, or changed boot output")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="studio-io-") as directory:
        root = Path(directory)
        elf, ihex = root / "Signals.elf", root / "Signals.hex"
        command = [args.helper.resolve(strict=True), "--smartlock", args.renode.resolve(strict=True), elf, ihex]
        env = {key: value for key, value in os.environ.items() if not key.startswith("SMARTLOCK_")}

        def boot(*flags):
            return subprocess.run([*command, *flags], check=True, cwd=root, timeout=600,
                                  env=env, text=True, stdout=subprocess.PIPE).stdout

        for case, defines, expected in (
            ("continuous", [], OBSERVED), ("early stop", ["-DSTOP_EARLY"], STOPPED),
            ("matched", ["-DMUX_MATCHED"], MATCHED), ("GPIO", ["-DMUX_GPIO"], GPIO),
            ("mismatch", ["-DMUX_MISMATCH"], MISMATCH),
            ("waiting for PC4", ["-DMUX_AFTER_PC4"], OBSERVED),
        ):
            subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-nostdlib", *defines,
                            "-Wl,-Ttext=0x08000000,-e,reset,-z,max-page-size=256", SOURCE, "-o", elf],
                           check=True, cwd=root, timeout=60)
            subprocess.run(["arm-none-eabi-objcopy", "-O", "ihex", elf, ihex], check=True, cwd=root, timeout=60)
            compare(boot(), boot("--observe-io"), expected)
            print(f"PASS synthetic F401 · {case} · TIM3/2 activity · USART2 TX 4 · unchanged boot report", flush=True)
            if "-DMUX_AFTER_PC4" in defines:
                compare(boot("--pc4-high"), boot("--pc4-high", "--observe-io"), AFTER_PC4)
                print("PASS manual PC4 · PB4 AF2 and PB3 output sampled together at 1050 ms", flush=True)


if __name__ == "__main__":
    main()
