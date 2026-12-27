#!/usr/bin/env python3
"""Build the independent FreeRTOS fixture and drive the same Studio CLI as a user."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile


BUILD = Path(__file__).resolve().parents[1] / "Firmware/SmartLockRTOS/build.sh"
OTHER_MODELS = ["--nor", "w25q64", "--eeprom", "c04", "--keypad", "sweep",
                "--mg200", "normal", "--rc522", "card", "--observe-io"]
EXPECTED = {
    "normal": (0, "Start Busy Idle Task1 Task2"),
    "inverted": (1, "Start Busy Idle Task1 Task2"),
    "stuck": (1, "Start Busy Timeout"),
    "silent": (0, "Start NoBusy"),
}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def check_output(log, mode):
    pc4, words = EXPECTED[mode]
    require("PASS 两份固件的 Flash 镜像一致" in log, "ELF/HEX mismatch")
    expected = (words.replace(" ", "\n") + "\n").encode()
    serial = re.findall(r"^USART1 TX (\d+) B · (.*)$", log, re.M)
    require(len(serial) == 1 and int(serial[0][0]) == len(expected)
            and bytes.fromhex(serial[0][1]) == expected, "unexpected USART1")
    require(re.search(rf"^1000 ms .* HCLK 84000 kHz .* PC4 {pc4} .* SysTick LOAD 16799 · 异常号 0$", log, re.M),
            "wrong feedback, tick or final exception")
    require(re.findall(r"^PC5 .*命令 (\S+)$", log, re.M) == ["0x12"], "PC5 decode")
    for line in log.splitlines():
        if "[WARNING]" in line:
            require(re.search(r"nvic: Trying to set the priority for interrupt (PendSV|SysTick) "
                              r"to 0xFF, but it should be maskable with 0xF0$", line), line)
    entries = {}
    for name, when in re.findall(r"^函数入口 · (\w+) · (.*)$", log, re.M):
        require(name not in entries, "duplicate function")
        if when == "本次未观测到":
            entries[name] = None
        else:
            match = re.fullmatch(r"首次到达 (\d+\.\d+) ms", when)
            require(match, "entry record")
            entries[name] = float(match[1])
    require(set(entries) == {"Start_TaskFunction", "Task1", "Task2", "NV400_SendCMD"}, "entry set")
    start, send = entries["Start_TaskFunction"], entries["NV400_SendCMD"]
    require(start is not None and send is not None and 0 <= start < send, "boot order")
    events = re.findall(r"^模型 · ([\d.]+) ms · (\S+) · (.*)$", log, re.M)
    actions = ["无应答"] if mode == "silent" else ["开始模拟播放"]
    if mode in ("normal", "inverted"):
        actions.append("模拟播放结束")
    require([(command, action) for _, command, action in events] ==
            [("0x12", action) for action in actions], "model events")
    accepted = float(events[0][0])
    require(27 < accepted - send < 29, "frame duration")
    task1, task2 = entries["Task1"], entries["Task2"]
    if mode in ("normal", "inverted"):
        end = float(events[1][0])
        require(abs(end - accepted - 80) < 0.003, "busy interval")
        require(task1 is not None and task2 is not None and end <= task1 <= task2 <= end + 2,
                "tasks must follow idle")
    else:
        require(task1 is None and task2 is None, "unexpected task entry on timeout")
    return f"PASS {mode} · PC4 {pc4} · {words} · Task1 {task1} · Task2 {task2}"


def check_idle_models(log):
    # The teaching image has no driver for the other five devices.
    for prefix, fragment in [
        ("SPI1", "片选期间 0 B · 读取 0 B · 编程 0 次 · 擦除 0 次"),
        ("EEPROM", "读 0 B · 写入 0 次 · 忙时 NACK 0 · 地址 NACK 0 · 写保护拦截 0"),
        ("CY8CMBR3116", "完整读取 0 次 · NACK 0 次 · XRES 拉低 0 次"),
        ("MG200", "请求 0 · RX 0 B · 已登记 0 个 ID · 拒绝 0 · 待发 0 B"),
        ("MFRC522", "读 0 / 写 0 · 寻卡 0 次"),
    ]:
        rows = [line for line in log.splitlines() if line.startswith(prefix + " · ")]
        require(len(rows) == 1 and rows[0].endswith(fragment), f"unexpected activity or missing {prefix}")
    # Reset ARR depends on timer width. Check every pertinent row exactly once.
    for prefix, expected in [
        ("内部通道", "1000 ms 末态 · 未模拟引脚选路或外接设备"),
        ("TIM3 CH1", "CEN=0 CCxE=0 · CCxS=0 OCxM=0 · PSC=0 ARR=65535 CCR=0"),
        ("TIM2 CH2", "CEN=0 CCxE=0 · CCxS=0 OCxM=0 · PSC=0 ARR=4294967295 CCR=0"),
        ("USART2 TX", "本次累计 0 字节"),
        ("全程统计 · TIM3 CH1", "边沿 0 次，高 0 ns"),
        ("全程统计 · TIM2 CH2", "边沿 0 次，高 0 ns"),
        ("两路同时为高", "累计 0 ns"),
        ("PB4 末态", "MODER=2 AFRL=0 · TIM3 CH1 需要 AF2 · 复用不匹配"),
        ("PB3 末态", "MODER=2 AFRL=0 · TIM2 CH2 需要 AF1 · 复用不匹配"),
    ]:
        rows = [line for line in log.splitlines() if line.startswith(prefix + " ")]
        separator = " " if prefix.startswith("全程统计") else " · "
        require(rows == [prefix + separator + expected], f"unexpected or missing {prefix}")
    serial = [line.rstrip() for line in log.splitlines() if line.startswith("USART6 TX ")]
    require(serial == ["USART6 TX 0 B ·"], "unexpected or missing USART6 TX")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    parser.add_argument("kernel", type=Path)
    parser.add_argument("--case", choices=EXPECTED)
    parser.add_argument("--with-peripherals", action="store_true",
                        help="also check five unused devices, timer end states and USART2/6 byte counts")
    args = parser.parse_args()
    extra = OTHER_MODELS if args.with_peripherals else []
    env = {key: value for key, value in os.environ.items() if not key.startswith("SMARTLOCK_")}
    with tempfile.TemporaryDirectory(prefix="studio-rtos-") as root:
        out = Path(root) / "demo"
        subprocess.run(["bash", BUILD, args.kernel.resolve(strict=True), out], check=True, env=env)
        for mode in ([args.case] if args.case else EXPECTED):
            result = subprocess.run([args.helper.resolve(strict=True), "--smartlock",
                                     args.renode.resolve(strict=True), out / "teaching.elf",
                                     out / "teaching.hex", "--voice", mode, "--observe-tasks", *extra],
                                    env=env, cwd=root, capture_output=True, text=True, timeout=600)
            try:
                result.check_returncode()
                report = check_output(result.stdout, mode)
                if args.with_peripherals:
                    check_idle_models(result.stdout)
                    report += " · five unused models idle · timer outputs inactive · USART2/6 silent"
                print(report, flush=True)
            except (ValueError, subprocess.CalledProcessError):
                print(result.stdout, result.stderr)
                raise


if __name__ == "__main__":
    main()
