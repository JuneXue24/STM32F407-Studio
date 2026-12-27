#!/usr/bin/env python3
"""Compare isolated Studio cold boots of one local F401 ELF/HEX pair. No raw log export."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile


MODES = {
    "off": None,
    "manual": None,
    "normal": "模拟播放 · 高忙低闲",
    "inverted": "模拟播放 · 低忙高闲",
    "stuck": "接收后持续忙 · PC4 高",
    "silent": "无应答 · PC4 低",
}
NAMES = ("Start_TaskFunction", "NV400_SendCMD", "Task1", "Task2")
SCHEDULER = ("vTaskStartScheduler", "xPortStartScheduler")
HEADER = ("场景", "PC4 采样", "PC5 解出 0x12/总数", "模型启动/结束", *NAMES,
          "TIM3 CH1", "TIM2 CH2", "USART1/2/6 字节", "末态异常号", "告警数",
          "TIM3 边沿", "TIM3 高电平 ns", "TIM2 边沿", "TIM2 高电平 ns", "同时为高 ns")

PIN_HEADER = HEADER[:13] + ("PB4 MODER/AFRL", "PB3 MODER/AFRL") + HEADER[13:]
MUX_COLUMNS = ("复用变化次数", "PB4 匹配 ns", "PB4 匹配期间 TIM3 高 ns", "PB3 匹配 ns", "PB3 匹配期间 TIM2 高 ns")
MUX_HEADER = PIN_HEADER[:15] + MUX_COLUMNS + PIN_HEADER[15:]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def summarize(log, mode, symbols=True, pins=False, mux_time=False, scheduler=False):
    """Keep the source name, raw UART contents, program counters and warning texts out of the table."""
    lines = log.splitlines()
    require(lines.count("PASS 两份固件的 Flash 镜像一致") == 1, "缺少 Flash 一致性证据")

    def one(prefix, pattern):
        rows = [row for row in lines if row.startswith(prefix)]
        match = re.fullmatch(pattern, rows[0]) if len(rows) == 1 else None
        require(match, f"{prefix} 记录缺失、重复或格式不符")
        return match.groups()

    manual = mode == "manual"
    limit = 1050 if manual else 1000
    require(lines.count("人工输入 PC4 高电平 50 ms，未模拟语音应答") == int(manual), "手动输入记录不符")
    samples = re.findall(r"^(\d+) ms · PC .*? · PC4 ([01]) · .* · 异常号 (\d+)$", log, re.M)
    require([int(row[0]) for row in samples] == ([1000, 1050] if manual else [1000]), "采样时刻不符")
    one("内部通道", rf"内部通道 · {limit} ms 末态 · 未模拟引脚选路或外接设备")

    def timer(prefix):
        cen, enabled, ccr = one(prefix, prefix + r" · CEN=([01]) CCxE=([01]) · "
                                r"(?:PWM[12]|CCxS=[0-3] OCxM=[0-7]) · PSC=\d+ ARR=\d+ CCR=(\d+)")
        return f"{cen}/{enabled}/{ccr}"

    def activity(channel):
        prefix = "全程统计 · " + channel
        edges, high = one(prefix, prefix + r" 边沿 (\d+) 次，高 (\d+) ns")
        require(int(edges) > 0 or int(high) == 0, "无边沿时不应累计高电平")
        return edges, high

    def mux(pin, channel, af):
        prefix = f"PB{pin} 末态"
        mode_bits, actual, status = one(prefix, prefix + r" · MODER=([0-3]) AFRL=([0-9]|1[0-5]) · "
                                        + f"{channel} 需要 AF{af} · (复用匹配|未启用复用|复用不匹配)")
        expected = "未启用复用" if mode_bits != "2" else ("复用匹配" if int(actual) == af else "复用不匹配")
        require(status == expected, f"PB{pin} 复用结论与寄存器不符")
        return f"{mode_bits}/{actual}"

    pin_fields = (mux(4, "TIM3 CH1", 2), mux(3, "TIM2 CH2", 1)) if pins or mux_time else ()
    e3, h3 = activity("TIM3 CH1")
    e2, h2 = activity("TIM2 CH2")
    overlap, = one("两路同时为高", r"两路同时为高 · 累计 (\d+) ns")
    require(int(overlap) <= min(int(h3), int(h2)) and int(h3) + int(h2) - int(overlap) <= limit * 1_000_000,
            "内部通道累计时间超出观测范围")

    def matched_times(pin, channel, high):
        prefix = f"PB{pin} 匹配"
        matched, active = one(prefix, prefix + rf" ([0-9]{{1,10}}) ns · 其中 {channel} 为高 ([0-9]{{1,10}}) ns")
        window = limit * 1_000_000
        require(int(active) <= min(int(matched), int(high)) and
                int(high) - int(active) <= window - int(matched), f"PB{pin} 匹配时间与通道统计不符")
        return matched, active

    timing = ()
    if mux_time:
        count, scope = one("复用变化共", r"复用变化共 ([0-9]{1,10}) 次 · (按写入顺序|仅列最近 32 次，统计覆盖全程)")
        require((int(count) > 32) == scope.startswith("仅列"), "复用变化次数与截断标记不符")
        timing = (count, *matched_times(4, "TIM3 CH1", h3), *matched_times(3, "TIM2 CH2", h2))
        if not int(count):
            require(pin_fields == ("2/0", "2/0") and not any(map(int, timing)), "无复用变化时应保持 AF0")

    tx1, = one("USART1 TX", r"USART1 TX (\d+) B · .*")
    tx2, = one("USART2 TX", r"USART2 TX · 本次累计 (\d+) 字节")
    tx6, = one("USART6 TX", r"USART6 TX (\d+) B · .*")

    model = "未接入"
    if MODES[mode]:
        start, finish, pin = one("NV400F", "NV400F · " + re.escape(MODES[mode]) +
                                 r" · 启动 (\d+) 次 · 完成 (\d+) 次 · 模型 PC4 ([01])")
        require(int(finish) <= int(start), "模型完成次数异常")
        model = f"{start}/{finish}" + ("（与末态不同）" if pin != samples[-1][1] else "")
    else:
        require(not any(row.startswith(("NV400F", "模型 ·")) for row in lines), "意外接入模型")

    commands = re.findall(r"^PC5 · .* · 命令 (0x[0-9A-F]{2})$", log, re.M)
    require(len(commands) <= 32 and len(commands) == sum(row.startswith("PC5 ·") for row in lines),
            "PC5 命令记录不完整")
    decoded = f"{commands.count('0x12')}/{len(commands)}" + ("（仅前 32 条）" if len(commands) == 32 else "")
    entries = {}
    for row in lines:
        if not row.startswith("函数入口"):
            continue
        match = re.fullmatch(r"函数入口 · (\w+) · (?:本次未观测到|首次到达 (\d+\.\d{3}) ms)", row)
        require(match, "函数记录格式不符")
        name, when = match.groups()
        require(name in NAMES + SCHEDULER and name not in entries, "未知或重复的函数入口")
        require(when is None or float(when) <= limit, "函数时刻越界")
        entries[name] = when or "未命中"
    require(bool(entries) == symbols, "缺少函数入口记录，去符号镜像请使用 --no-symbols")
    prefix = (mode, "→".join(row[1] for row in samples), decoded, model)
    if scheduler:
        require(symbols, "调度器对照需要函数符号")
        return (*prefix, *(entries.get(name, "无符号") for name in SCHEDULER + NAMES))
    return (*prefix, *(entries.get(name, "无符号" if symbols else "未启用") for name in NAMES),
            timer("TIM3 CH1"), timer("TIM2 CH2"), f"{tx1}/{tx2}/{tx6}", samples[-1][2], str(log.count("[WARNING]")),
            *pin_fields, *timing, e3, h3, e2, h2, overlap)


def stage(source, destination, signature):
    require(source.is_file() and 0 < source.stat().st_size <= 32_000_000, "镜像必须是 32 MB 以内的普通文件")
    with source.open("rb") as stream:
        data = stream.read(32_000_001)
    require(len(data) <= 32_000_000 and data.startswith(signature), "请依次提供 AXF / ELF 和 Intel HEX")
    destination.write_bytes(data)


def main():
    parser = argparse.ArgumentParser(description="在本机比较同一对 F401 镜像的隔离冷启动，仅打印摘要")
    for name in ("helper", "renode", "elf", "hex"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--case", action="append", choices=MODES, help="可重复指定，默认运行六种场景")
    parser.add_argument("--no-symbols", action="store_true", help="跳过函数入口观测")
    parser.add_argument("--pins", action="store_true", help="增加 PB4、PB3 的末态 MODER/AFRL 两列")
    parser.add_argument("--mux-time", action="store_true", help="导出 25 列，含引脚末态、复用变化次数及匹配时长")
    parser.add_argument("--scheduler", action="store_true", help="单独输出调度器、语音与任务入口对照，不用于离线复用页")
    args = parser.parse_args()
    if args.scheduler and (args.no_symbols or args.pins or args.mux_time):
        parser.error("--scheduler 是独立的带符号对照表，不能与 --no-symbols、--pins 或 --mux-time 合用")
    cases = args.case or list(MODES)
    if len(cases) != len(set(cases)):
        parser.error("同一场景仅需指定一次")
    env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTLOCK_")}
    try:
        with tempfile.TemporaryDirectory(prefix="studio-compare-") as directory:
            root = Path(directory)
            elf, ihex = root / "input.elf", root / "input.hex"
            stage(args.elf, elf, b"\x7fELF")
            stage(args.hex, ihex, b":")
            base = [args.helper.resolve(strict=True), "--smartlock", args.renode.resolve(strict=True),
                    elf, ihex, "--observe-io"]
            if not args.no_symbols:
                base.append("--observe-tasks")
            rows = []
            for mode in cases:
                flags = ["--voice", mode] if MODES[mode] else (["--pc4-high"] if mode == "manual" else [])
                result = subprocess.run([*base, *flags], cwd=root, env=env, capture_output=True,
                                        text=True, timeout=600)
                if result.returncode:
                    if "FAIL 两份固件的 Flash 镜像一致" in result.stderr:
                        raise ValueError("两份 Flash 镜像不一致，请核对构建版本")
                    if "任务入口观测需要带有可识别函数符号" in result.stderr:
                        raise ValueError("缺少可识别函数符号，请核对镜像或使用 --no-symbols")
                    raise ValueError(f"{mode} 失败，请用 Studio 单独核对该场景")
                rows.append(summarize(result.stdout, mode, not args.no_symbols, pins=args.pins,
                                      mux_time=args.mux_time, scheduler=args.scheduler))
    except (OSError, subprocess.TimeoutExpired):
        parser.error("无法读取镜像、启动辅助工具或等待超时")
    except ValueError as error:
        parser.error(str(error))
    print("两份 Flash 镜像一致。首次入口以 ms 计，采样在 1000 ms，manual 另采 1050 ms。")
    if args.scheduler:
        print("仅观测函数首次进入，不能单凭调用调度器判定调度成功、任务阻塞原因或业务完成。")
        for row in [HEADER[:4] + SCHEDULER + NAMES, *rows]:
            print("\t".join(row))
        return
    print("TIM 末态为 CEN/CCxE/CCR，最后五列记录全程内部活动，未观测外部接线。")
    print("仅列出解码记录，0 条不能排除波形缺失。函数入口和模型反馈不能证明业务完成。")
    header = MUX_HEADER if args.mux_time else PIN_HEADER if args.pins else HEADER
    for row in [header, *rows]:
        print("\t".join(row))


if __name__ == "__main__":
    main()
