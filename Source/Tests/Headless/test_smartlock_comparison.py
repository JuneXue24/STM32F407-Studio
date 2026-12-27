"""Offline inputs for the redacted Studio cold boot comparison."""
import importlib.util
from pathlib import Path
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/compare-smartlock-startup.py"
SPEC = importlib.util.spec_from_file_location("comparison", SCRIPT)
COMPARE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(COMPARE)


def example(mode):
    manual = mode == "manual"
    rows = [
        "private.elf · ARM ELF / AXF",
        "PASS 两份固件的 Flash 镜像一致",
        f"内部通道 · {1050 if manual else 1000} ms 末态 · 未模拟引脚选路或外接设备",
        "TIM3 CH1 · CEN=1 CCxE=1 · PWM1 · PSC=83 ARR=99 CCR=0",
        "TIM2 CH2 · CEN=0 CCxE=0 · CCxS=0 OCxM=0 · PSC=0 ARR=4294967295 CCR=0",
        "USART2 TX · 本次累计 0 字节",
        "全程统计 · TIM3 CH1 边沿 4 次，高 250000 ns",
        "全程统计 · TIM2 CH2 边沿 4 次，高 750000 ns",
        "两路同时为高 · 累计 250000 ns",
        "函数入口 · Task1 · 首次到达 201.510 ms",
        "函数入口 · Task2 · 本次未观测到",
        "PC5 · 10.100 ms · 起始低 15.000 ms · 命令 0x12",
        "1000 ms · PC 0x0800AAAA · HCLK 84000 kHz · PC4 0 · SysTick LOAD 16799 · 异常号 0",
        "USART1 TX 4 B · AB CD EF 00",
        "USART6 TX 0 B · ",
        "[WARNING] private diagnostic",
    ]
    if manual:
        rows += ["人工输入 PC4 高电平 50 ms，未模拟语音应答",
                 "1050 ms · PC 0x0800AAAA · HCLK 84000 kHz · PC4 1 · SysTick LOAD 16799 · 异常号 0"]
    if COMPARE.MODES[mode]:
        rows.append(f"NV400F · {COMPARE.MODES[mode]} · 启动 0 次 · 完成 0 次 · 模型 PC4 0")
    return "\n".join(rows)


class SmartLockComparisonTests(unittest.TestCase):
    def test_summary_separates_evidence_and_redacts(self):
        for mode in COMPARE.MODES:
            row = COMPARE.summarize(example(mode), mode)
            self.assertEqual(len(row), len(COMPARE.HEADER))
            self.assertEqual(row[1], "0→1" if mode == "manual" else "0")
            self.assertEqual(row[2:4], ("1/1", "0/0" if COMPARE.MODES[mode] else "未接入"))
            self.assertEqual(row[4:8], ("无符号", "无符号", "201.510", "未命中"))
            self.assertEqual(row[8:13], ("1/1/0", "0/0/0", "4/0/0", "0", "1"))
            self.assertEqual(row[13:], ("4", "250000", "4", "750000", "250000"))
            for value in ("private", "AB CD", "0x0800"):
                self.assertNotIn(value, str(row))

    def test_scheduler_table_does_not_shift_existing_columns(self):
        original = example("manual")
        kernel = "函数入口 · vTaskStartScheduler · 首次到达 0.010 ms"
        port = "函数入口 · xPortStartScheduler · 本次未观测到"
        full = "\n".join((original, port, kernel))
        for options in ({}, {"scheduler": False}):
            self.assertEqual(COMPARE.summarize(full, "manual", **options), COMPARE.summarize(original, "manual"))
        row = COMPARE.summarize(full, "manual", scheduler=True)
        self.assertEqual(row, ("manual", "0→1", "1/1", "未接入", "0.010", "未命中",
                               "无符号", "无符号", "201.510", "未命中"))
        self.assertEqual(COMPARE.summarize(original, "manual", scheduler=True)[4:6], ("无符号", "无符号"))
        for bad in [full + "\n" + kernel, full.replace("0.010 ms", "1050.001 ms"),
                    full.replace("xPortStartScheduler", "unrecognized")]:
            self.assertRaises(ValueError, COMPARE.summarize, bad, "manual", scheduler=True)

    def test_symbol_opt_out_and_mismatched_pc4(self):
        text = "\n".join(line for line in example("normal").splitlines() if not line.startswith("函数入口"))
        text = text.replace("模型 PC4 0", "模型 PC4 1")
        self.assertRaises(ValueError, COMPARE.summarize, text, "normal")
        row = COMPARE.summarize(text, "normal", False)
        self.assertIn("与末态不同", row[3])
        self.assertEqual(row[4:8], ("未启用",) * 4)

    def test_malformed_or_ambiguous_records_block_table(self):
        log = example("normal")
        for broken in [log.replace("PASS", "FAIL"), log.replace("201.510", "1000.010"),
                       log.replace("Task2", "Task1"), log.replace("TIM3 CH1", "TIM2 CH2"),
                       log.replace("1000 ms", "1050 ms"), log.replace("0x12", "0xQQ"),
                       log.replace("完成 0", "完成 1"), log.replace("USART2", "USART1")]:
            self.assertRaises(ValueError, COMPARE.summarize, broken, "normal")
        for mode in ("manual", "off", "stuck"):
            self.assertRaises(ValueError, COMPARE.summarize, log, mode)

    def test_activity_rejects_missing_repeated_and_impossible_totals(self):
        log = example("normal")
        for bad in [log.replace("全程统计", "旧版"),
                    log + "\n两路同时为高 · 累计 250000 ns",
                    log.replace("累计 250000 ns", "累计 250001 ns"),
                    log.replace("边沿 4 次", "边沿 0 次", 1),
                    log.replace("高 750000 ns", "高 1000000001 ns")]:
            self.assertRaises(ValueError, COMPARE.summarize, bad, "normal")
        manual = example("manual").replace("高 750000 ns", "高 1050000000 ns")
        self.assertEqual(COMPARE.summarize(manual, "manual")[-2], "1050000000")

    def test_optional_mux_fields_are_consistent_and_preserve_legacy_schema(self):
        base = example("normal")
        pb4 = "PB4 末态 · MODER=1 AFRL=2 · TIM3 CH1 需要 AF2 · 未启用复用"
        pb3 = "PB3 末态 · MODER=2 AFRL=1 · TIM2 CH2 需要 AF1 · 复用匹配"
        log = "\n".join([base, pb4, pb3])
        current = COMPARE.summarize(log, "normal", pins=True)
        legacy = COMPARE.summarize(base, "normal")
        self.assertEqual(len(current), len(COMPARE.PIN_HEADER))
        self.assertEqual(current[13:15], ("1/2", "2/1"))
        self.assertEqual(current[:13] + current[15:], legacy)
        self.assertEqual(COMPARE.summarize(log, "normal"), legacy)
        for bad in (base, log + "\n" + pb3, log.replace("未启用复用", "复用匹配"),
                    log.replace("AFRL=2", "AFRL=16"), log.replace("AFRL=1", "AFRL=0")):
            self.assertRaises(ValueError, COMPARE.summarize, bad, "normal", pins=True)

    def test_mux_time_includes_pins_and_preserves_existing_columns(self):
        for mode in COMPARE.MODES:
            window = 1_050_000_000 if mode == "manual" else 1_000_000_000
            log = "\n".join([example(mode),
                             "PB4 末态 · MODER=2 AFRL=2 · TIM3 CH1 需要 AF2 · 复用匹配",
                             "PB3 末态 · MODER=2 AFRL=1 · TIM2 CH2 需要 AF1 · 复用匹配",
                             "复用变化共 37 次 · 仅列最近 32 次，统计覆盖全程",
                             f"PB4 匹配 {window} ns · 其中 TIM3 CH1 为高 250000 ns",
                             "PB3 匹配 950000000 ns · 其中 TIM2 CH2 为高 500000 ns",
                             "复用变化 +123 ns · PB4 MODER=2 AFRL=2 · PB3 MODER=2 AFRL=1"])
            row = COMPARE.summarize(log, mode, mux_time=True)
            self.assertEqual(len(row), len(COMPARE.MUX_HEADER))
            self.assertEqual(row[15:20], ("37", str(window), "250000", "950000000", "500000"))
            self.assertEqual(row, COMPARE.summarize(log, mode, pins=True, mux_time=True))
            self.assertEqual(row[:15] + row[20:], COMPARE.summarize(log, mode, pins=True))
            self.assertEqual(row[:13] + row[20:], COMPARE.summarize(log, mode))
            self.assertNotIn("private", str(row))

    def test_mux_time_rejects_contradictory_intersections_and_truncation(self):
        log = "\n".join([example("off"),
                         "PB4 末态 · MODER=2 AFRL=0 · TIM3 CH1 需要 AF2 · 复用不匹配",
                         "PB3 末态 · MODER=2 AFRL=0 · TIM2 CH2 需要 AF1 · 复用不匹配",
                         "复用变化共 0 次 · 按写入顺序",
                         "PB4 匹配 0 ns · 其中 TIM3 CH1 为高 0 ns",
                         "PB3 匹配 0 ns · 其中 TIM2 CH2 为高 0 ns"])
        self.assertEqual(COMPARE.summarize(log, "off", mux_time=True)[15:20], ("0",) * 5)
        changed = log.replace("共 0 次", "共 2 次")
        for bad in [log.replace("PB4 匹配 0", "PB4 匹配 1"), log.replace("共 0", "共 33"),
                    log.replace("按写入顺序", "仅列最近 32 次，统计覆盖全程"),
                    log.replace("AFRL=0", "AFRL=5"), log.replace("PB3 匹配", "旧版"),
                    changed.replace("PB4 匹配 0", "PB4 匹配 999999999"),
                    changed.replace("TIM2 CH2 为高 0", "TIM2 CH2 为高 1"),
                    changed.replace("PB4 匹配 0", "PB4 匹配 1000000001"),
                    changed.replace("共 2", "共 -1"), changed + "\n" + changed.splitlines()[-1]]:
            self.assertRaises(ValueError, COMPARE.summarize, bad, "off", mux_time=True)

    def test_stage_keeps_one_copy_and_rejects_swapped_formats(self):
        with tempfile.TemporaryDirectory() as tmp:
            src, dest = Path(tmp) / "source", Path(tmp) / "image"
            src.write_bytes(b"\x7fELFexample")
            self.assertRaises(ValueError, COMPARE.stage, src, dest, b":")
            self.assertFalse(dest.exists())
            COMPARE.stage(src, dest, b"\x7fELF")
            src.write_bytes(b"changed")
            self.assertEqual(dest.read_bytes(), b"\x7fELFexample")
