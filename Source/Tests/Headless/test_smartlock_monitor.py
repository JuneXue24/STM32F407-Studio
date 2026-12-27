"""Offline negative controls for the independent Renode monitor checks."""
import importlib.util
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import struct
import tempfile
import unittest


def load_script(name):
    script = Path(__file__).resolve().parents[2] / f"Scripts/check-smartlock-{name}.py"
    spec = importlib.util.spec_from_file_location(name, script)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


TIMING = load_script("timing")
SIGNALS = load_script("signals")
IO = load_script("io")


class SmartLockMonitorTests(unittest.TestCase):
    def test_mux_csv_requires_exact_rows_and_no_private_fields(self):
        header = ("record,sequence,time_ns,pb4_moder,pb4_afrl,pb4_matched,pb3_moder,pb3_afrl,pb3_matched,"
                  "total_changes,retained_changes,omitted_changes,truncated,pb4_matched_ns,"
                  "tim3_ch1_high_while_matched_ns,pb3_matched_ns,tim2_ch2_high_while_matched_ns\n")
        entry = "change,1,0,2,2,1,2,1,1,,,,,,,,\n"
        summary = "summary,,1000000000,2,2,1,2,1,1,1,1,0,0,1000000000,250000000,1000000000,750000000\n"
        content = header + entry + summary
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / "observed.csv"
            file.write_text(content)
            IO.check_csv(file, IO.MATCHED)
            for bad in [header + summary, header + entry, header + summary + entry,
                        content + "private.elf\n", content.replace("change,1", "change,0"),
                        content.replace("250000000,", "249500000,")]:
                file.write_text(bad)
                self.assertRaises(ValueError, IO.check_csv, file, IO.MATCHED)

    def test_io_observation_changes_only_expected_lines(self):
        baseline = ("PASS 两份固件的 Flash 镜像一致\n1000 ms · 异常号 0\n"
                    "USART1 TX 0 B · \nUSART6 TX 0 B · \n")
        observed = baseline + "\n".join(IO.OBSERVED)
        IO.compare(baseline, observed)
        for broken in [baseline, observed.replace("CCR=250", "CCR=750"),
                       observed.replace("4 字节", "5 字节"), observed.replace("异常号 0", "异常号 3"),
                       observed.replace("USART6 TX 0", "USART6 TX 4"), observed + "\n" + IO.OBSERVED[0]]:
            self.assertRaises(ValueError, IO.compare, baseline, broken)
        self.assertRaises(ValueError, IO.compare, observed, observed)

    def test_early_stop_cannot_pass_as_idle_or_continuous(self):
        baseline = ("PASS 两份固件的 Flash 镜像一致\n1000 ms · 异常号 0\n"
                    "USART1 TX 0 B · \nUSART6 TX 0 B · \n")
        observed = baseline + "\n".join(IO.STOPPED)
        IO.compare(baseline, observed, IO.STOPPED)
        self.assertRaises(ValueError, IO.compare, baseline, observed)
        for before, after in [("边沿 4 次", "边沿 0 次"), ("高 750000 ns", "高 0 ns"),
                              ("累计 250000 ns", "累计 0 ns")]:
            self.assertRaises(ValueError, IO.compare, baseline, observed.replace(before, after), IO.STOPPED)

    def test_mux_reports_cannot_be_interchanged_for_identical_pwm(self):
        baseline = ("PASS 两份固件的 Flash 镜像一致\n1000 ms · 异常号 0\n"
                    "USART1 TX 0 B · \nUSART6 TX 0 B · \n")
        for expected in (IO.OBSERVED, IO.MATCHED, IO.GPIO, IO.MISMATCH, IO.SWITCHING, IO.BURST):
            report = baseline + "\n".join(expected)
            IO.compare(baseline, report, expected)
            for other in (IO.OBSERVED, IO.MATCHED, IO.GPIO, IO.MISMATCH, IO.SWITCHING, IO.BURST):
                if other is not expected:
                    self.assertRaises(ValueError, IO.compare, baseline, report, other)
            for pin in expected[7:]:
                self.assertRaises(ValueError, IO.compare, baseline, report.replace(pin, ""), expected)
                self.assertRaises(ValueError, IO.compare, baseline, report + "\n" + pin, expected)

    def test_last_pause_must_use_the_new_mux_and_both_samples(self):
        baseline = ("PASS 两份固件的 Flash 镜像一致\n1000 ms · PC4 0 · 异常号 0\n"
                    "1050 ms · PC4 1 · 异常号 0\nUSART1 TX 0 B · \nUSART6 TX 0 B · \n")
        block = "\n".join(IO.AFTER_PC4)
        IO.compare(baseline, baseline + block, IO.AFTER_PC4)
        for before, after in [("1000100000 ns", "1000000000 ns"), ("12400000 ns", "12500000 ns")]:
            self.assertRaises(ValueError, IO.compare, baseline, baseline + block.replace(before, after), IO.AFTER_PC4)
        stale = block.replace(IO.GPIO[8], IO.MATCHED[8])
        self.assertRaises(ValueError, IO.compare, baseline, baseline + stale, IO.AFTER_PC4)
        for bad in [baseline.replace("PC4 1", "PC4 0"), baseline.replace("1050", "1000"),
                    baseline.replace("PC4 1 · 异常号 0", "PC4 1 · 异常号 3")]:
            self.assertRaises(ValueError, IO.compare, bad, bad + block, IO.AFTER_PC4)

    def test_async_monitor_warning_does_not_split_counts(self):
        warning = "[20:36:59.6876] " + SIGNALS.DROPPED + "\n"
        for index in range(len("TXCOUNT_4") + 1):
            row = "TXCOUNT_4"
            merged = row[:index] + warning + row[index:] + "\n"
            self.assertEqual(SIGNALS.separate_diagnostic(merged), row + "\n\n" + SIGNALS.DROPPED)
        self.assertEqual(SIGNALS.separate_diagnostic(warning * 2).count(SIGNALS.DROPPED), 2)
        other = warning.replace("usart2", "usart6")
        self.assertEqual(SIGNALS.separate_diagnostic(other), other)

    def test_pc5_requires_exact_trace_and_independent_pc4(self):
        seq = TIMING.Sequence()
        seq.frame(0x12, True)
        seq.frame(0x00, False, count=7)
        header = bytearray(56 + 264 * 4)
        struct.pack_into("<i", header, 0, 1)
        struct.pack_into("<i", header, 52, len(seq.edges))
        payload = b"".join(struct.pack("<qii", *event) for event in seq.edges)
        record = bytes((1, 0, 0)) + b"".join(struct.pack("<qBB", *event) for event in seq.events)
        log = "0x30\n0x20\n0x20\n0x20\n"
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            trace = root / "trace.bin"
            voice = root / "voice.bin"
            trace.write_bytes(header + payload)
            voice.write_bytes(record)
            seq.verify(root, log)
            self.assertRaises(ValueError, seq.verify, root, log.replace("0x30", "0x20"))
            self.assertRaises(ValueError, seq.verify, root, log + "[ERROR] unexpected\n")
            for index in (32, 48, len(header) + 16):
                damaged = header + payload
                damaged[index] ^= 1
                trace.write_bytes(damaged)
                self.assertRaises(ValueError, seq.verify, root, log)
            trace.write_bytes(header + payload)
            voice.write_bytes(record[:-1] + b"\x00")
            self.assertRaises(ValueError, seq.verify, root, log)

    def test_final_rise_on_either_side_of_busy_deadline(self):
        for offset in (-1, 0, 1):
            seq = TIMING.Sequence()
            seq.busy_boundary(offset)
            self.assertEqual(len(seq.edges), 37)
            self.assertEqual(seq.edges[-1], (108_800_000 + offset * 1000, 37, 1))
            end = (108_800_000, 1, 0x12)
            if offset < 0:
                self.assertEqual(seq.events[1:], [(108_799_000, 2, 0x34), end])
                self.assertEqual(seq.feedback, [1, 1, 0])
            else:
                start = 108_800_000 + offset * 1000
                self.assertEqual(seq.events[1:], [end, (start, 0, 0x34), (start + 80_000_000, 1, 0x34)])
                self.assertEqual(seq.feedback, [1, 1, 1, 0])

    def test_serial_backend_path_is_private_and_absolute(self):
        capture = Path("/tmp/studio-signals-abc_123/uart2.bin")
        commands = SIGNALS.program(capture)
        self.assertIn(f"CreateFileBackend @{capture}\n", commands)
        self.assertIn(f"CloseFileBackend @{capture}\n", commands)
        for path in ("uart2.bin", "/tmp/output.bin", "/tmp/studio-signals-x;quit/uart2.bin"):
            self.assertRaises(ValueError, SIGNALS.program, Path(path))

    def test_timer_snapshots_and_uart_guard(self):
        rows = [SIGNALS.DROPPED, "0x00000000", "BUFFER_0 0", "BUFFER_0 0"]
        rows.extend(["TXCOUNT_0", "TXCOUNT_4", "TXCOUNT_4", "TXCOUNT_0"])
        # Synthetic internal timer data only, including repeated reads at 3100 us.
        rows.extend("""IOACT_100000 100000 1 100000 1 1 100000 1
IOACT_400000 250000 2 250000 0 1 400000 1
IOACT_800000 250000 2 250000 0 2 750000 0
IOACT_1100000 350000 3 350000 1 3 850000 1
IOACT_1100000 350000 4 350000 0 3 850000 1
IOACT_1100000 350000 4 350000 0 4 850000 0
IOACT_1100000 350000 5 350000 1 5 850000 1
IOACT_1100000 350000 6 350000 0 5 850000 1
IOACT_2100000 350000 6 350000 0 7 1600000 1
IOACT_3100000 350000 6 350000 0 8 1600000 0
IOACT_3100000 350000 6 350000 0 8 1600000 0
IOACT_0 0 0 0 0 0 0 0
IOACT_100000 0 0 100000 1 0 0 0
IOACT_100000 0 1 100000 0 0 0 0""".splitlines())
        snapshots = [[] for _ in range(10)]
        for timer, selected, width, levels in [(3, 1, 250, "1001001000"), (2, 2, 750, "1101101110")]:
            for step, level in enumerate(levels):
                reset = step >= (7 if timer == 3 else 9)
                enabled = int(step < (4 if timer == 3 else 5) or (step >= 6 and not reset))
                channels = [f"{n},0,0,0,0,00000000,00000000,0,0,0,0" for n in range(1, 5)]
                if not reset:
                    channels[selected - 1] = f"{selected},0,6,{enabled},{level},{width:08X},00000000,0,0,0,0"
                snapshots[step].append(f"TIMCH_{timer} 0 0 0 0 0|" + ";".join(channels))
        for index, pair in enumerate(snapshots):
            rows.extend([f"SAMPLE_{index}", *pair])
        log = "\n".join(rows)
        # Synthetic parser fixtures must not print live hardware-model PASS lines.
        with redirect_stdout(StringIO()):
            SIGNALS.check(log, b"LAB\n")
            SIGNALS.check(log.replace("TIMCH_3", "[INFO] cpu: TIMCH_3", 1), b"LAB\n")
            self.assertRaises(ValueError, SIGNALS.check, log + "\n" + rows[-1], b"LAB\n")
            self.assertRaises(ValueError, SIGNALS.check, log.replace("SAMPLE_8", "SAMPLE_7"), b"LAB\n")
            self.assertRaises(ValueError, SIGNALS.check, log.replace("TXCOUNT_4", "TXCOUNT_5"), b"LAB\n")
            self.assertRaises(ValueError, SIGNALS.check, log.replace("IOACT_", "MISSING_", 1), b"LAB\n")
            for before, after in [("IOACT_3100000 350000", "IOACT_3100000 349999"),
                                  ("6 350000 0 8", "6 350000 0 9"),
                                  ("0 100000 1 0", "1 100000 1 0")]:
                self.assertIn(before, log)
                self.assertRaises(ValueError, SIGNALS.check, log.replace(before, after, 1), b"LAB\n")
            for extra in ("[WARNING] other device", SIGNALS.DROPPED, "IOACT_0 0 0 0 0 0 0 0"):
                self.assertRaises(ValueError, SIGNALS.check, log + "\n" + extra, b"LAB\n")
            self.assertRaises(ValueError, SIGNALS.check, log.replace(SIGNALS.DROPPED, ""), b"LAB\n")
            self.assertRaises(ValueError, SIGNALS.check, log, b"LAB")
            self.assertRaises(ValueError, SIGNALS.check, log, b"LAB\n\xA5")
            self.assertRaises(ValueError, SIGNALS.check, "\n".join(rows[:-1]), b"LAB\n")
            self.assertRaises(ValueError, SIGNALS.check, log.replace("0x00000000", "0x00002008"), b"LAB\n")
            for before, after in [("BUFFER_0", "BUFFER_1"), ("000000FA", "000000FB"),
                                  ("6,1,1", "6,1,0"), ("TIMCH_2", "TIMCH_3")]:
                self.assertRaises(ValueError, SIGNALS.check, log.replace(before, after, 1), b"LAB\n")


if __name__ == "__main__":
    unittest.main()
