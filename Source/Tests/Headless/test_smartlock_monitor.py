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


class SmartLockMonitorTests(unittest.TestCase):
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

    def test_serial_backend_path_is_private_and_absolute(self):
        capture = Path("/tmp/studio-signals-abc_123/uart2.bin")
        commands = SIGNALS.program(capture)
        self.assertIn(f"CreateFileBackend @{capture}\n", commands)
        self.assertIn(f"CloseFileBackend @{capture}\n", commands)
        for path in ("uart2.bin", "/tmp/output.bin", "/tmp/studio-signals-x;quit/uart2.bin"):
            self.assertRaises(ValueError, SIGNALS.program, Path(path))

    def test_timer_snapshots_and_uart_guard(self):
        rows = [SIGNALS.DROPPED, "0x00000000", "BUFFER_0 0", "BUFFER_0 0"]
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
            for extra in ("[WARNING] other device", SIGNALS.DROPPED):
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
