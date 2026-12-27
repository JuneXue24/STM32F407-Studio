#!/usr/bin/env python3
"""F401 timer channel and USART2 isolation. No actuator, external link or user image."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ASSETS = Path(__file__).resolve().parents[1] / "Sources/LabCore/Resources"
MODELS = ("XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD", "XYDTransmitCount", "XYDSmartActivity")
DROPPED = ("[WARNING] usart2: Trying to transmit a character, "
           "but the transmitter is not enabled. dropping.")
TIMER2, TIMER3 = 0x40000000, 0x40000400


def write(address, value):
    return f"sysbus WriteDoubleWord {address:#x} {value:#x}"


def program(capture):
    # Renode resolves a relative file backend under its installation directory.
    # Construct the monitor token only from the generated private path.
    if not re.fullmatch(r"/tmp/studio-signals-[a-z0-9_]+/uart2[.]bin", str(capture)):
        raise ValueError("unexpected temporary file path")
    commands = ["logLevel 2"] + [f"include @{name}.cs" for name in MODELS] + [
        'mach create "studio_signals"', "machine LoadPlatformDescription @SmartLockF401.repl",
        "sysbus.txCount Snapshot",
        # WFI, branch back to WFI. Only the isolated monitor drives the experiment.
        write(0x08000000, 0x20018000), write(0x08000004, 0x08000009),
        write(0x08000008, 0xE7FDBF30), "sysbus.cpu VectorTableOffset 0x08000000",
        "sysbus.cpu SP 0x20018000", "sysbus.cpu PC 0x08000009",
        f"sysbus.usart2 CreateFileBackend @{capture}",
        write(0x40023840, (1 << 17) | 3), write(0x40004408, 365), write(0x4000440C, 0x2008),
    ]
    commands += [write(0x40004404, byte) for byte in b"LAB\n"]
    commands.append("sysbus.txCount Snapshot")
    # Change the mux inside a pulse without changing the internal PWM.
    moder, af = 0x40020400, 0x40020420
    mux = "sysbus.activity MuxSnapshot"
    commands += [write(0x40023830, 2), mux]
    for base, mode, enable, compare, width in (
        (TIMER3, 0x60, 1, 0x34, 250), (TIMER2, 0x6000, 0x10, 0x38, 750)
    ):
        commands += [write(base + offset, value) for offset, value in (
            (0x28, 83), (0x2C, 999), (0x18, mode), (compare, width),
            (0x14, 1), (0x20, enable), (0, 1)
        )]

    def snapshot(index):
        return [f'console_log "SAMPLE_{index}"', "sysbus.timer3 ChannelSnapshot",
                "sysbus.timer2 ChannelSnapshot", "sysbus.activity Snapshot"]

    for index, delta in enumerate((100, 300, 400, 300)):
        commands += [f'emulation RunFor "0.{delta:06d}"', *snapshot(index)]
        if index == 0:
            commands += ["sysbus WriteWord 0x40020420 0x1000", "sysbus WriteWord 0x40020422 2",
                         write(af, 0x21000), write(af, 0x21001), write(moder, 0x281)]
        elif index == 1:
            commands.append(write(moder, 0x240))
        elif index == 2:
            commands.append(write(moder, 0x280))
    commands += [mux, mux]
    for index, base in enumerate((TIMER3, TIMER2), 4):
        commands += [write(base + 0x20, 0), *snapshot(index)]
    # Restore both at 1100 us, reset one, then span a full timer period.
    # Pending compare callbacks must not undo a reset or affect the other timer.
    commands += [write(TIMER3 + 0x20, 1), write(TIMER2 + 0x20, 0x10), *snapshot(6),
                 "sysbus.timer3 Reset", *snapshot(7), 'emulation RunFor "0.001000"', *snapshot(8),
                 "sysbus.timer2 Reset", 'emulation RunFor "0.001000"', *snapshot(9),
                 "sysbus.activity Snapshot", "sysbus.activity Reset", "sysbus.activity Snapshot",
                 # A reset of just the observer must retain a driven high level.
                 write(TIMER3 + 0x18, 0x50), write(TIMER3 + 0x20, 1), write(TIMER3, 1),
                 "sysbus.activity Reset", 'emulation RunFor "0.000100"', "sysbus.activity Snapshot",
                 mux, "sysbus.timer3 Reset", "sysbus.activity Snapshot",
                 "sysbus.usart2 Reset", "sysbus ReadDoubleWord 0x4000440C",
                 write(0x40004404, 0xA5), "sysbus.txCount Snapshot",
                 "sysbus.txCount Reset", "sysbus.txCount Snapshot"]
    # The first two transitions leave the ring, but their timing must survive.
    commands += [write(af, 0x51000), 'emulation RunFor "0.000010"', write(af, 0x21000)]
    commands += [write(af, 0x51000), write(af, 0x21000)] * 16
    commands += [mux, "sysbus.gpioPortB Reset", mux]
    commands += [f"sysbus.usart2 CloseFileBackend @{capture}",
                 "sysbus.uart1Capture DrainBuffer", "sysbus.uart6Capture DrainBuffer"]
    return "\n".join(commands) + "\n"


def check_activity(log):
    # Virtual microseconds. Both timers start high at t=0. At 1100 us they
    # toggle several times while stopped, adding edges but no high time.
    expected = [
        # elapsed, overlap, TIM3 (edges, high, level), TIM2 (edges, high, level)
        (100, 100, 1, 100, 1, 1, 100, 1),
        (400, 250, 2, 250, 0, 1, 400, 1),
        (800, 250, 2, 250, 0, 2, 750, 0),
        (1100, 350, 3, 350, 1, 3, 850, 1),
        (1100, 350, 4, 350, 0, 3, 850, 1),
        (1100, 350, 4, 350, 0, 4, 850, 0),
        (1100, 350, 5, 350, 1, 5, 850, 1),
        (1100, 350, 6, 350, 0, 5, 850, 1),
        (2100, 350, 6, 350, 0, 7, 1600, 1),
        (3100, 350, 6, 350, 0, 8, 1600, 0),
        (3100, 350, 6, 350, 0, 8, 1600, 0),
        (0, 0, 0, 0, 0, 0, 0, 0),
        (100, 0, 0, 100, 1, 0, 0, 0),
        (100, 0, 1, 100, 0, 0, 0, 0),
    ]
    rows = [line.strip() for line in log.splitlines() if line.strip().startswith("IOACT_")]
    if len(rows) != len(expected):
        raise ValueError(f"expected {len(expected)} activity records, received {len(rows)}")
    for index, (row, values) in enumerate(zip(rows, expected)):
        ns = [value * 1000 if i in (0, 1, 3, 6) else value for i, value in enumerate(values)]
        if row != "IOACT_" + " ".join(map(str, ns)):
            raise ValueError(f"activity sample {index}: {row} != {ns}")


def check_mux(log):
    rows = [line.strip() for line in log.splitlines() if line.strip().startswith("MUX_")]
    pulses = ("MUX_1100000 4 1000000 250000 600000 400000"
              ";100000,10,1;100000,10,33;400000,9,33;800000,10,33")
    tail = ";110000,10,81;110000,10,33" * 16
    expected = ["MUX_0 0 0 0 0 0", pulses, pulses, "MUX_100000 0 100000 100000 100000 0",
                "MUX_110000 34 100000 100000 110000 0" + tail,
                "MUX_110000 35 100000 100000 110000 0;" + tail.split(";", 2)[2] + ";110000,10,0"]
    if rows != expected:
        raise ValueError(f"unexpected GPIOB history: {rows}")
    print("PASS GPIOB · halfword writes · partial pulses · repeated snapshot · 32 retained · resets")


def separate_diagnostic(log):
    # Renode's async logger can split monitor output even inside "TXCOUNT_4".
    # Move only the complete, timestamped disabled-TX line. Preserve every
    # occurrence so the exact diagnostic count and unknown warnings are checked.
    pattern = r"\[\d{2}:\d{2}:\d{2}\.\d+\] " + re.escape(DROPPED) + r"\r?\n"
    cleaned, count = re.subn(pattern, "", log)
    return cleaned + ("\n" + DROPPED) * count


def check(log, payload):
    # The final 0xA5 intentionally targets the disabled transmitter.
    if sum(line.strip().endswith(DROPPED) for line in log.splitlines()) != 1:
        raise ValueError("expected exactly one disabled USART2 diagnostic")
    failures = [line for line in log.splitlines()
                if re.search(r"\[ERROR\]|\[WARNING\]|error executing|No such command|Bad parameters", line)
                and "Translation cache size" not in line and not line.strip().endswith(DROPPED)]
    if failures:
        raise ValueError(failures[:3])
    buffers = [row.strip() for row in log.splitlines() if row.strip().startswith("BUFFER_")]
    if payload != b"LAB\n" or buffers != ["BUFFER_0 0", "BUFFER_0 0"]:
        raise ValueError(f"isolated USART2 {payload!r} or USART1/6 {buffers} mismatch")
    if re.findall(r"^0x[0-9A-Fa-f]+$", log, re.M) != ["0x00000000"]:
        raise ValueError("USART2 CR1 did not return to its reset value")
    counts = [line.strip() for line in log.splitlines() if line.strip().startswith("TXCOUNT_")]
    if counts != ["TXCOUNT_0", "TXCOUNT_4", "TXCOUNT_4", "TXCOUNT_0"]:
        raise ValueError(f"unexpected USART2 byte counts: {counts}")
    check_activity(log)
    tags = re.findall(r"\b(?:SAMPLE|TIMCH)_\d+\b", log)
    sequence = [tag for step in range(10) for tag in (f"SAMPLE_{step}", "TIMCH_3", "TIMCH_2")]
    if tags != sequence:
        raise ValueError(f"incomplete or reordered timer samples: {tags}")
    expected = {
        3: (1, 250, [(1, 1), (1, 0), (1, 0), (1, 1), (0, 0), (0, 0)]),
        2: (2, 750, [(1, 1), (1, 1), (1, 0), (1, 1), (1, 1), (0, 0)]),
    }
    for timer, (channel, width, samples) in expected.items():
        samples += [(1, 1)]
        samples += [(0, 0)] * 3 if timer == 3 else [(1, 1), (1, 1), (0, 0)]
        observed = []
        for row in re.findall(rf"TIMCH_{timer} [^|\n]*\|([0-9a-fA-F,;]+)", log):
            channels = row.split(";")
            if len(channels) != 4:
                raise ValueError("truncated timer snapshot")
            fields = channels[channel - 1].split(",")
            reset = len(observed) >= (7 if timer == 3 else 9)
            if (len(fields) != 11 or fields[:3] != [str(channel), "0", "0" if reset else "6"]
                    or int(fields[5], 16) != (0 if reset else width)
                    or (reset and any(int(value, 16) for value in fields[6:]))):
                raise ValueError(fields)
            observed.append((int(fields[3]), int(fields[4])))
        if observed != samples:
            raise ValueError(f"TIM{timer} CH{channel} {observed} != {samples}")
        print(f"PASS TIM{timer} CH{channel} · {width} µs / 1000 µs · internal samples {observed}")
    print("PASS activity · 14 snapshots · 350/1600 us high · 350 us overlap · reset while high")
    print("PASS synthetic USART2 TX · LAB + LF · 0xA5 dropped after reset · USART1/6 silent")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renode", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="studio-signals-", dir="/tmp") as temp:
        root = Path(temp)
        for name in [model + ".cs" for model in MODELS] + ["SmartLockF401.repl"]:
            shutil.copy(ASSETS / name, root)
        board = root / "SmartLockF401.repl"
        board.write_text(board.read_text().replace(
            "gpioPortB: GPIOPort.STM32_GPIOPort @ sysbus <0x40020400, +0x400>",
            "gpioPortB: Lab.XYDSmartPortB @ sysbus <0x40020400, +0x400>\n    observer: activity"))
        with board.open("a") as platform:
            platform.write("\ntxCount: Lab.XYDTransmitCount @ sysbus\n    uart: usart2\n")
            platform.write("""
activity: Lab.XYDSmartActivity @ sysbus
timer3:
    Channel1 -> activity@0
timer2:
    Channel2 -> activity@1
""")
        capture = root / "uart2.bin"
        # Batch commands avoid interactive echo interleaved with virtual-time logs.
        # Keep warnings enabled, including the one expected disabled TX diagnostic.
        (root / "signals.resc").write_text(program(capture))
        result = subprocess.run([args.renode.resolve(strict=True), "--disable-gui", "--console", "--plain", "-P", "-1"],
                                cwd=root, input="include @signals.resc\nquit\n", text=True, check=True, timeout=360,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                env={**os.environ, "TMPDIR": temp, "XYD_SESSION_ROOT": temp})
        log = separate_diagnostic(result.stdout)
        check_mux(log)
        check(log, capture.read_bytes() if capture.is_file() else None)


if __name__ == "__main__":
    main()
