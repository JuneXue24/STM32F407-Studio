"""真实 Clang 交叉编译回归；只验 ELF 与构建契约，不声称固件已执行。"""
from pathlib import Path
import struct
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[2]
SCRIPTS = SOURCE / "Scripts"
# These two vector tables contain relocations, resolved by build-smartlock.sh.
F401_ASSEMBLY = {"smartlock-f401.S", "smartlock-lcd.S"}
SIGNALS = {"Continuous", "Stopped", "Matched", "GPIO", "Mismatch", "Switching"}
F401_PROBES = {"SmartLock" + kind + "Probe.elf"
               for kind in ("", "LCD", "MG200", "RC522", "Keypad", "EEPROM", "NOR", "Voice", *SIGNALS)}


class FirmwareBuildTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="studio-firmware-test-")
        self.addCleanup(self.directory.cleanup)
        self.work = Path(self.directory.name)

    def build(self, source, output, optimized=False):
        return subprocess.run([sys.executable, *(["-O"] if optimized else []),
                               str(SCRIPTS / "build-fixture.py"), str(output), str(source),
                               "cortex-m3" if source.stem.startswith("mini103") else "cortex-m4"],
                              cwd=self.work, capture_output=True, text=True)

    def check_elf(self, path, initial_sp=0x20020000):
        raw = path.read_bytes()
        header = struct.unpack_from("<16sHHIIIIIHHHHHH", raw)
        self.assertEqual(header[0][:7], b"\x7fELF\x01\x01\x01")
        self.assertEqual(header[1:4], (2, 40, 1))  # ELF32 ARM executable
        self.assertEqual(header[9:11], (32, 1))
        kind, offset, vaddr, paddr, filesz, memsz, flags, align = struct.unpack_from("<8I", raw, header[5])
        self.assertEqual((kind, vaddr, paddr, flags, align), (1, 0x08000000, 0x08000000, 5, 256))
        self.assertEqual(filesz, memsz)
        self.assertLessEqual(offset + filesz, len(raw))
        self.assertEqual(offset % align, vaddr % align)
        stack, reset = struct.unpack_from("<II", raw, offset)
        self.assertEqual(stack, initial_sp)
        self.assertEqual(reset, header[4])
        self.assertEqual(reset & 1, 1)
        self.assertTrue(vaddr <= reset & ~1 < vaddr + filesz)
        return raw[offset:offset + filesz]

    @unittest.skipUnless(shutil.which("arm-none-eabi-gcc"), "requires Arm GNU Toolchain")
    def test_eeprom_record_lessons(self):
        build = runpy.run_path(str(SCRIPTS / "check-smartlock-records.py"))["build"]
        build(self.work)
        # Compare Flash payloads from the two build paths using the same compiler.
        (self.work / "Scripts").mkdir()
        (self.work / "Firmware").mkdir()
        target = self.work / "Sources/LabCore/Resources"
        target.mkdir(parents=True)
        script = shutil.copy(SCRIPTS / "build-smartlock-records.sh", self.work / "Scripts")
        shutil.copytree(SOURCE / "Tests/Fixtures/SmartLock", self.work / "Tests/Fixtures/SmartLock")
        shutil.copy(SOURCE / "Firmware/smartlock-eeprom.c", self.work / "Firmware")
        subprocess.run(["bash", script], cwd=self.work, check=True)
        images = set()
        for name in ("boot", "store", "clear"):
            image = self.check_elf(self.work / (name + ".elf"), 0x20018000)
            rebuilt = target / f"SmartLockRecord{name.title()}.elf"
            self.assertEqual(image, self.check_elf(rebuilt, 0x20018000), name)
            images.add(image)
        self.assertEqual(len(images), 3)

    def test_bundled_eeprom_record_lessons(self):
        resources = SOURCE / "Sources/LabCore/Resources"
        images = {self.check_elf(resources / f"SmartLockRecord{name}.elf", 0x20018000)
                  for name in ("Boot", "Store", "Clear")}
        self.assertEqual(len(images), 3)

    @unittest.skipUnless(shutil.which("arm-none-eabi-gcc"), "requires Arm GNU Toolchain")
    def test_eeprom_mirror_lessons(self):
        lesson = runpy.run_path(str(SCRIPTS / "check-smartlock-mirror.py"))
        lesson["build"](self.work)
        images = {self.check_elf(self.work / (name + ".elf"), 0x20018000)
                  for name in ("inspect", "initialize", "repair")}
        self.assertEqual(len(images), 3)

    def test_all_assembly_fixtures(self):
        sources = sorted((SOURCE / "Firmware").glob("*.S")) + sorted((SOURCE / "Tests/Fixtures").glob("*.S"))
        sources += sorted((SOURCE / "Examples").glob("*.S"))
        self.assertTrue(F401_ASSEMBLY.issubset({source.name for source in sources}))
        sources = [source for source in sources if source.name not in F401_ASSEMBLY]
        self.assertGreaterEqual(len(sources), 20)
        for source in sources:
            with self.subTest(source=source.name):
                output = self.work / (source.stem + ".elf")
                result = self.build(source, output)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.check_elf(output, 0x20005000 if source.stem.startswith("mini103") else 0x20020000)
        print(f"真实汇编构建及 ELF 验证：{len(sources)} 份", flush=True)

    def check_smartlock(self, directory):
        self.assertEqual({p.name for p in directory.glob("SmartLock*Probe.elf")}, F401_PROBES)
        for name in sorted(F401_PROBES):
            with self.subTest(probe=name):
                self.check_elf(directory / name, 0x20018000)

    def test_smartlock_bundled_elf(self):
        self.check_smartlock(SOURCE / "Sources/LabCore/Resources")

    @unittest.skipUnless(shutil.which("arm-none-eabi-gcc"), "需要 GNU Arm 工具链重新链接 F401 探针")
    def test_smartlock_linked_firmware(self):
        # Run the same script as the app developer without overwriting checked-in probes.
        (self.work / "Scripts").mkdir()
        (self.work / "Firmware").mkdir()
        resources = self.work / "Sources/LabCore/Resources"
        resources.mkdir(parents=True)
        script = shutil.copy(SCRIPTS / "build-smartlock.sh", self.work / "Scripts")
        shutil.copytree(SOURCE / "Tests/Fixtures/SmartLock", self.work / "Tests/Fixtures/SmartLock")
        for source in (SOURCE / "Firmware").glob("smartlock-*"):
            shutil.copy(source, self.work / "Firmware")
        subprocess.run(["bash", script], cwd=self.work, check=True)
        self.check_smartlock(resources)
        # Detect even byte-identical accidental rebuilds of unrelated probes.
        original = {name: (resources / name).read_bytes() for name in F401_PROBES}
        signals = {"SmartLock" + kind + "Probe.elf" for kind in SIGNALS}
        # ELF metadata is toolchain-specific. Compare only bytes loaded into F401 Flash.
        payloads = set()
        for name in signals:
            payload = self.check_elf(resources / name, 0x20018000)
            bundled = SOURCE / "Sources/LabCore/Resources" / name
            self.assertEqual(payload, self.check_elf(bundled, 0x20018000), name)
            payloads.add(payload)
        self.assertEqual(len(payloads), len(SIGNALS))
        for flag, chosen in [("--voice-only", {"SmartLockVoiceProbe.elf"}), ("--signals-only", signals)]:
            for name in F401_PROBES:
                (resources / name).write_bytes(b"previous output")
            subprocess.run(["bash", script, flag], cwd=self.work, check=True)
            for name in F401_PROBES:
                expected = original[name] if name in chosen else b"previous output"
                self.assertEqual((resources / name).read_bytes(), expected, (flag, name))

    def test_repeat_build_is_identical(self):
        source = SOURCE / "Firmware/board-fixture.S"
        outputs = [self.work / name for name in ("first.elf", "second.elf")]
        for output in outputs:
            result = self.build(source, output)
            self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(outputs[0].read_bytes(), outputs[1].read_bytes())
        # 固定汇编示例可与仓库原有二进制交叉核对，无需 Apple 编译器。
        self.assertEqual(outputs[0].read_bytes(), (SOURCE / "Firmware/board-fixture.elf").read_bytes())

    def test_invalid_input_preserves_destination_even_with_optimization(self):
        prefix = ".syntax unified\n.cpu cortex-m4\n.thumb\n.text\n.word 0x20020000\n.word 0x08000009\n"
        cases = {
            "relocation": (prefix + "bl missing_symbol\n", "no relocations"),
            "extra_data": (prefix + "nop\n.data\n.word 123\n", "all allocated data"),
            "short_vector": (".text\n.word 0x20020000\n", "reset vector"),
            "invalid_vector": (".text\n.word 0x20020000\n.word 0x08000008\nnop\n", "Thumb reset vector"),
        }
        for name, (assembly, message) in cases.items():
            for optimized in (False, True):
                with self.subTest(case=name, optimized=optimized):
                    source = self.work / (name + ".S")
                    source.write_text(assembly)
                    output = self.work / "existing.elf"
                    output.write_bytes(b"previous validated firmware")
                    result = self.build(source, output, optimized)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(message, result.stderr)
                    self.assertEqual(output.read_bytes(), b"previous validated firmware")

    def test_debug_demo_symbols_and_lines(self):
        output = self.work / "debug.elf"
        result = subprocess.run([sys.executable, str(SCRIPTS / "build-debug-demo.py"), str(output)],
                                cwd=self.work, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.check_elf(output)
        # 使用平台独立工具读取生成物，避免依赖构建器自己的解析逻辑。
        if sys.platform == "darwin" and not shutil.which("readelf"):
            symbols = subprocess.check_output(["xcrun", "nm", str(output)], text=True)
            lines = subprocess.check_output(["xcrun", "dwarfdump", "--debug-line", str(output)], text=True)
            for name in ("input_value", "sum", "doubled"):
                self.assertIn(name, symbols)
            self.assertIn("debug-demo.c", lines)
            self.assertRegex(lines, r"0x0*8000200\b")
            return
        result = subprocess.run(["readelf", "--wide", "--symbols", "--debug-dump=decodedline", str(output)],
                                capture_output=True, text=True, check=True)
        self.assertNotIn("Warning", result.stderr)
        for name in ("input_value", "sum", "doubled", "debug-demo.c", "0x8000200"):
            self.assertIn(name, result.stdout)

    def test_debug_step_demo_symbols_and_lines(self):
        output = self.work / "debug-step.elf"
        result = subprocess.run([sys.executable, str(SCRIPTS / "build-debug-step-demo.py"), str(output)],
                                cwd=self.work, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.check_elf(output)
        if sys.platform == "darwin" and not shutil.which("readelf"):
            symbols = subprocess.check_output(["xcrun", "nm", str(output)], text=True)
            lines = subprocess.check_output(["xcrun", "dwarfdump", "--debug-line", str(output)], text=True)
            for name in ("loop_counter", "accum_sum", "fact_result", "irq_count"):
                self.assertIn(name, symbols)
            self.assertIn("debug-step-demo.c", lines)
            self.assertRegex(lines, r"0x0*8000200\b")
            return
        result = subprocess.run(["readelf", "--wide", "--symbols", "--debug-dump=decodedline", str(output)],
                                capture_output=True, text=True, check=True)
        self.assertNotIn("Warning", result.stderr)
        for name in ("loop_counter", "accum_sum", "fact_result", "irq_count", "debug-step-demo.c", "0x8000200"):
            self.assertIn(name, result.stdout)

    def test_debug_vars_demo_symbols_and_dwarf(self):
        output = self.work / "debug-vars.elf"
        result = subprocess.run([sys.executable, str(SCRIPTS / "build-debug-vars-demo.py"), str(output)],
                                cwd=self.work, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.check_elf(output)
        if sys.platform == "darwin" and not shutil.which("readelf"):
            symbols = subprocess.check_output(["xcrun", "nm", str(output)], text=True)
            info = subprocess.check_output(["xcrun", "dwarfdump", "--debug-info", str(output)], text=True)
            for name in ("g_packet", "g_node_a", "g_node_b", "g_null_ptr", "g_addr_table", "g_local_result"):
                self.assertIn(name, symbols)
            for token in ("SensorPacket", "ListNode", "inspect_locals", "shadow_val", "DW_TAG_lexical_block"):
                self.assertIn(token, info)
            return
        result = subprocess.run(["readelf", "--wide", "--symbols", "--debug-dump=info", str(output)],
                                capture_output=True, text=True, check=True)
        self.assertNotIn("Warning", result.stderr)
        for token in ("g_packet", "g_node_a", "g_node_b", "g_null_ptr", "SensorPacket", "ListNode", "shadow_val"):
            self.assertIn(token, result.stdout)

    def test_debug_stack_demo_symbols_and_dwarf(self):
        output = self.work / "debug-stack.elf"
        result = subprocess.run([sys.executable, str(SCRIPTS / "build-debug-stack-demo.py"), str(output)],
                                cwd=self.work, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.check_elf(output)
        if sys.platform == "darwin" and not shutil.which("readelf"):
            symbols = subprocess.check_output(["xcrun", "nm", str(output)], text=True)
            lines = subprocess.check_output(["xcrun", "dwarfdump", "--debug-line", str(output)], text=True)
            for name in ("level1_top", "level2_mid", "level3_leaf", "recurse_sum",
                         "irq0_handler", "irq_worker", "pendsv_handler",
                         "task_entry", "task_worker", "mixed_nosource_entry",
                         "g_data_decoy", "g_task_stack"):
                self.assertIn(name, symbols)
            self.assertIn("debug-stack-demo.c", lines)
            self.assertRegex(lines, r"0x0*8000200\b")
            return
        result = subprocess.run(["readelf", "--wide", "--symbols", "--debug-dump=decodedline", str(output)],
                                capture_output=True, text=True, check=True)
        self.assertNotIn("Warning", result.stderr)
        for token in ("level1_top", "level2_mid", "level3_leaf", "recurse_sum",
                      "pendsv_handler", "mixed_nosource_entry", "debug-stack-demo.c"):
            self.assertIn(token, result.stdout)

    def test_diagnostic_dwarf_has_no_local_build_directory(self):
        for kind in ("hardfault", "memguard"):
            demo = "debug-" + kind + "-demo"
            generated = self.work / (demo + ".elf")
            subprocess.run([sys.executable, str(SCRIPTS / ("build-" + demo + ".py")), str(generated)],
                           cwd=self.work, check=True)
            for path in [generated, SCRIPTS.parent / "Firmware" / (demo + ".elf")]:
                with self.subTest(image=path.name):
                    raw = path.read_bytes()
                    self.assertFalse(any(token in raw for token in
                                         (b"/Users/", b"/home/", str(SCRIPTS.parent).encode())))

    def test_debug_hardfault_demo_symbols_and_dwarf(self):
        output = self.work / "debug-hardfault.elf"
        result = subprocess.run([sys.executable, str(SCRIPTS / "build-debug-hardfault-demo.py"), str(output)],
                                cwd=self.work, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.check_elf(output)
        if sys.platform == "darwin" and not shutil.which("readelf"):
            symbols = subprocess.check_output(["xcrun", "nm", str(output)], text=True)
            lines = subprocess.check_output(["xcrun", "dwarfdump", "--debug-line", str(output)], text=True)
            for name in ("hardfault_handler", "record_hardfault_c", "hardfault_park",
                         "trigger_undef_instr", "trigger_access_fault", "trigger_corrupted_stack",
                         "dispatch_fault_scenario", "g_fault_record", "g_fault_scenario"):
                self.assertIn(name, symbols)
            self.assertIn("debug-hardfault-demo.c", lines)
            self.assertRegex(lines, r"0x0*8000200\b")
            return
        result = subprocess.run(["readelf", "--wide", "--symbols", "--debug-dump=decodedline", str(output)],
                                capture_output=True, text=True, check=True)
        self.assertNotIn("Warning", result.stderr)
        for token in ("hardfault_handler", "trigger_undef_instr", "trigger_access_fault",
                      "trigger_corrupted_stack", "g_fault_record", "debug-hardfault-demo.c"):
            self.assertIn(token, result.stdout)

    def test_debug_memguard_demo_symbols_and_dwarf(self):
        output = self.work / "debug-memguard.elf"
        result = subprocess.run([sys.executable, str(SCRIPTS / "build-debug-memguard-demo.py"), str(output)],
                                cwd=self.work, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.check_elf(output)
        expected_symbols = (
            "init_memguard_zones", "run_last_legal_byte_write",
            "run_cross_boundary_write", "run_task_stack_near_limit",
            "g_sentinel_head", "g_sentinel_tail", "g_task_stack_guard",
            "g_guarded_buf", "g_task_stack", "g_heap_pool",
            "g_memguard_record", "g_memguard_scenario",
        )
        if sys.platform == "darwin" and not shutil.which("readelf"):
            symbols = subprocess.check_output(["xcrun", "nm", str(output)], text=True)
            lines = subprocess.check_output(["xcrun", "dwarfdump", "--debug-line", str(output)], text=True)
            for name in expected_symbols:
                self.assertIn(name, symbols)
            self.assertIn("debug-memguard-demo.c", lines)
            self.assertRegex(lines, r"0x0*8000200\b")
            return
        result = subprocess.run(["readelf", "--wide", "--symbols", "--debug-dump=decodedline", str(output)],
                                capture_output=True, text=True, check=True)
        self.assertNotIn("Warning", result.stderr)
        for token in (*expected_symbols, "debug-memguard-demo.c"):
            self.assertIn(token, result.stdout)


if __name__ == "__main__":
    unittest.main()
