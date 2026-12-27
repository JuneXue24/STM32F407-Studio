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
]
STOPPED = [
    OBSERVED[0],
    "TIM3 CH1 · CEN=0 CCxE=0 · PWM1 · PSC=83 ARR=999 CCR=0",
    "TIM2 CH2 · CEN=0 CCxE=0 · PWM1 · PSC=83 ARR=999 CCR=0",
    OBSERVED[3],
    "全程统计 · TIM3 CH1 边沿 4 次，高 250000 ns",
    "全程统计 · TIM2 CH2 边沿 4 次，高 750000 ns",
    "两路同时为高 · 累计 250000 ns",
]


def compare(baseline, observed, expected=OBSERVED):
    lines = [line.rstrip() for line in baseline.splitlines()]
    after = [line.rstrip() for line in observed.splitlines()]
    if any(line.startswith(("内部通道", "USART2 TX", "TIM3 CH", "TIM2 CH", "全程统计", "两路同时为高")) for line in lines):
        raise ValueError("unexpected observation in default mode")
    if not all(item in lines for item in ("PASS 两份固件的 Flash 镜像一致", "USART1 TX 0 B ·", "USART6 TX 0 B ·")):
        raise ValueError("image equivalence or serial isolation failed")
    if "[WARNING]" in baseline or not any(line.startswith("1000 ms ") and line.endswith("异常号 0") for line in lines):
        raise ValueError("unexpected warning or CPU state")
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

        for case, defines, expected in (("continuous", [], OBSERVED), ("early stop", ["-DSTOP_EARLY"], STOPPED)):
            subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-nostdlib", *defines,
                            "-Wl,-Ttext=0x08000000,-e,reset,-z,max-page-size=256", SOURCE, "-o", elf],
                           check=True, cwd=root, timeout=60)
            subprocess.run(["arm-none-eabi-objcopy", "-O", "ihex", elf, ihex], check=True, cwd=root, timeout=60)
            compare(boot(), boot("--observe-io"), expected)
            print(f"PASS synthetic F401 · {case} · TIM3/2 activity · USART2 TX 4 · unchanged boot report", flush=True)


if __name__ == "__main__":
    main()
