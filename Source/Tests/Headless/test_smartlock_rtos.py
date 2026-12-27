"""CLI log validation only. No actual kernel, emulator or course image here."""
import importlib.util
from pathlib import Path
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/check-smartlock-rtos.py"
SPEC = importlib.util.spec_from_file_location("smartlock_rtos", SCRIPT)
RTOS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RTOS)


def sample(mode):
    pc4, words = RTOS.EXPECTED[mode]
    output = (words.replace(" ", "\n") + "\n").encode()
    success = mode in ("normal", "inverted")
    task1 = "首次到达 109.000 ms" if success else "本次未观测到"
    task2 = "首次到达 109.100 ms" if success else "本次未观测到"
    action = "无应答" if mode == "silent" else "开始模拟播放"
    end = "模型 · 108.800 ms · 0x12 · 模拟播放结束" if success else ""
    event = "" if mode in ("off", "manual") else f"模型 · 28.800 ms · 0x12 · {action}"
    extra = """人工输入 PC4 高电平 50 ms，未模拟语音应答
1050 ms · PC 0x08000186 · HCLK 84000 kHz · PA0 0 · PC4 1 · SysTick LOAD 16799 · 异常号 0""" if mode == "manual" else ""
    return f"""PASS 两份固件的 Flash 镜像一致
函数入口 · vTaskStartScheduler · 首次到达 0.001 ms
函数入口 · xPortStartScheduler · 首次到达 0.003 ms
函数入口 · Start_TaskFunction · 首次到达 0.010 ms
函数入口 · NV400_SendCMD · 首次到达 1.000 ms
函数入口 · Task1 · {task1}
函数入口 · Task2 · {task2}
{event}
{end}
PC5 · 1.000 ms · 起始低 15.000 ms · 命令 0x12
1000 ms · PC 0x08000186 · HCLK 84000 kHz · PA0 0 · PC4 {pc4} · SysTick LOAD 16799 · 异常号 0
{extra}
USART1 TX {len(output)} B · {output.hex(" ")}
"""


class SmartLockRTOSLogTests(unittest.TestCase):
    def test_all_modes(self):
        for mode in RTOS.EXPECTED:
            with self.subTest(mode=mode):
                self.assertTrue(RTOS.check_output(sample(mode), mode).startswith("PASS "))

    def test_partial_symbol_requires_complete_normal_path(self):
        full = sample("normal")
        start = "函数入口 · Start_TaskFunction · 首次到达 0.010 ms\n"
        missing = full.replace(start, "")
        self.assertIn("Start 无符号", RTOS.check_output(missing, "normal", partial=True))
        self.assertRaises(ValueError, RTOS.check_output, missing, "normal")
        for bad in (full, full.replace(start, "函数入口 · Start_TaskFunction · 本次未观测到\n"),
                    missing.replace("Task2", "Task1"), missing.replace("0x12", "0x34"),
                    missing.replace("0.003 ms", "1.100 ms"), missing + "[ERROR] unexpected"):
            self.assertRaises(ValueError, RTOS.check_output, bad, "normal", partial=True)

    def test_startup_control_markers_and_entries(self):
        for mode, marker, reload in (("hold", b"BeforeScheduler\n", 0),
                                     ("suspended", b"StartSuspended\n", 16799)):
            lines = ["PASS 两份固件的 Flash 镜像一致",
                     "NV400F · 模拟播放 · 高忙低闲 · 启动 0 次 · 完成 0 次 · 模型 PC4 0",
                     f"1000 ms · PC 0x08000186 · HCLK 84000 kHz · PC4 0 · SysTick LOAD {reload} · 异常号 0",
                     f"USART1 TX {len(marker)} B · {marker.hex(' ')}"]
            for i, task in enumerate(("vTaskStartScheduler", "xPortStartScheduler", "Start_TaskFunction",
                                      "NV400_SendCMD", "Task1", "Task2")):
                when = f"首次到达 0.00{i+1} ms" if i < 2 and mode == "suspended" else "本次未观测到"
                lines.append(f"函数入口 · {task} · {when}")
            log = "\n".join(lines)
            self.assertIn("Start 有符号未命中", RTOS.check_blocked(log, mode))
            for bad in (log.replace("本次未观测到", "首次到达 0.004 ms", 1),
                        log.replace("SysTick LOAD ", "SysTick LOAD 1"), log.replace("启动 0", "启动 1"),
                        log.replace("0a", "0b"), log.replace("异常号 0", "异常号 3"),
                        log + "\nPC5 · 1.000 ms · 起始低 15.000 ms · 命令 0x12", log + "\n" + lines[0],
                        log.replace(lines[6], ""), log + "\n函数入口 · broken"):
                with self.subTest(mode=mode, bad=bad):
                    self.assertRaises(ValueError, RTOS.check_blocked, bad, mode)

    def test_scheduler_and_unconnected_controls(self):
        log = sample("manual")
        for bad in [log.replace("0.001 ms", "0.006 ms"), log.replace("0.003 ms", "0.011 ms"),
                    log.replace("xPortStartScheduler", "Task1"), log.replace("PC4 1", "PC4 0"),
                    log.replace("1050 ms", "1100 ms"), log.replace("人工输入", "模型输入"),
                    log + "NV400F · 模拟播放", log + "模型 · 28.800 ms · 0x12 · 无应答",
                    log.replace("PC5 · 1.000", "PC5 · 2.000"), log.replace("15.000", "5.000")]:
            self.assertRaises(ValueError, RTOS.check_output, bad, "manual")
        self.assertRaises(ValueError, RTOS.check_output, log, "off")
        self.assertRaises(ValueError, RTOS.check_output, sample("off"), "manual")

    def test_unused_models_must_be_present_and_quiet(self):
        lines = [
            "SPI1 · 示例 · 片选期间 0 B · 读取 0 B · 编程 0 次 · 擦除 0 次",
            "EEPROM · 示例 · 读 0 B · 写入 0 次 · 忙时 NACK 0 · 地址 NACK 0 · 写保护拦截 0",
            "CY8CMBR3116 · 示例 · 完整读取 0 次 · NACK 0 次 · XRES 拉低 0 次",
            "MG200 · 示例 · 请求 0 · RX 0 B · 已登记 0 个 ID · 拒绝 0 · 待发 0 B",
            "MFRC522 · 示例 · 读 0 / 写 0 · 寻卡 0 次",
            "内部通道 · 1000 ms 末态 · 未模拟引脚选路或外接设备",
            "TIM3 CH1 · CEN=0 CCxE=0 · CCxS=0 OCxM=0 · PSC=0 ARR=65535 CCR=0",
            "TIM2 CH2 · CEN=0 CCxE=0 · CCxS=0 OCxM=0 · PSC=0 ARR=4294967295 CCR=0",
            "USART2 TX · 本次累计 0 字节",
            "全程统计 · TIM3 CH1 边沿 0 次，高 0 ns",
            "全程统计 · TIM2 CH2 边沿 0 次，高 0 ns",
            "两路同时为高 · 累计 0 ns",
            "PB4 末态 · MODER=2 AFRL=0 · TIM3 CH1 需要 AF2 · 复用不匹配",
            "PB3 末态 · MODER=2 AFRL=0 · TIM2 CH2 需要 AF1 · 复用不匹配",
            "USART6 TX 0 B · ",
        ]
        log = "\n".join(lines)
        RTOS.check_idle_models(log)
        for line in lines:
            with self.subTest(line=line):
                self.assertRaises(ValueError, RTOS.check_idle_models, log.replace(line, ""))
                self.assertRaises(ValueError, RTOS.check_idle_models, log + "\n" + line)
                changed = line.replace(" 0 ", " 1 ", 1).replace("1000 ms", "900 ms").replace("CCxE=0", "CCxE=1").replace("AFRL=0", "AFRL=1")
                self.assertRaises(ValueError, RTOS.check_idle_models, log.replace(line, changed))

    def test_mismatches_are_not_success(self):
        for before, after in [
            ("109.000", "108.000"), ("109.100", "108.950"), ("108.800", "107.800"),
            ("Task2", "Other"), ("PC4 0", "PC4 1"), ("84000 kHz", "16000 kHz"),
            ("异常号 0", "异常号 3"), ("命令 0x12", "命令 0x34"),
            ("USART1 TX", "[WARNING] unexpected\nUSART1 TX"),
            ("USART1 TX 28", "USART1 TX 12"), ("Flash 镜像一致", "mismatch"),
        ]:
            with self.subTest(before=before):
                self.assertRaises(ValueError, RTOS.check_output, sample("normal").replace(before, after), "normal")
        for mode in ("silent", "stuck"):
            log = sample(mode).replace("本次未观测到", "首次到达 112.000 ms", 1)
            self.assertRaises(ValueError, RTOS.check_output, log, mode)


if __name__ == "__main__":
    unittest.main()
