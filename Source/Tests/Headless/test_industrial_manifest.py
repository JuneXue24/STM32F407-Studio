import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parents[3]
SOURCE_ROOT = REPO_ROOT / 'Source'
SCRIPT_PATH = SOURCE_ROOT / 'Scripts/check-industrial.py'
MANIFEST_PATH = SOURCE_ROOT / 'Tests/Headless/industrial-cases.json'

spec = importlib.util.spec_from_file_location('check_industrial', SCRIPT_PATH)
check_industrial = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_industrial)


class IndustrialManifestTests(unittest.TestCase):
    def setUp(self):
        self.manifest = check_industrial.load_manifest(MANIFEST_PATH)
        self.specs = check_industrial.case_spec_map(self.manifest, include_extended=True)

    def test_manifest_baseline_integrity(self):
        industrial = self.manifest['industrial_cases']
        self.assertEqual(len(industrial), 34)
        self.assertEqual(sum(c['expected_pass_count'] for c in industrial), 162)
        names = [c['case'] for c in industrial]
        self.assertEqual(len(names), len(set(names)), 'industrial_cases 存在重复用例名')

        # 检查固件和模板路径均在仓库中真实存在
        for entry in industrial + self.manifest['extended_cases']:
            fw = entry['firmware']
            elf_path = SOURCE_ROOT / 'Firmware' / fw
            asm_path = SOURCE_ROOT / 'Firmware' / fw.replace('.elf', '.S')
            self.assertTrue(elf_path.exists() or asm_path.exists(), f'缺少固件或汇编源: {fw}')
            if 'template' in entry:
                self.assertTrue((REPO_ROOT / entry['template']).exists(), f'缺少模板: {entry["template"]}')
            if 'expected_ids' in entry:
                self.assertEqual(len(entry['expected_ids']), len(set(entry['expected_ids'])))
                self.assertEqual(len(entry['expected_ids']), entry['expected_pass_count'])

    def test_pilot_sensor_burst_pass_and_mutations(self):
        sensor_spec = self.specs['sensor-burst']
        good_lines = [
            'SRAM 00001980 00005DC2 000060A0 00000001',
            'PASS [sensor.tmp102.temp_and_cfg|source=firmware] TMP102',
            'PASS [sensor.ina219.bus_voltage|source=firmware] INA219',
            'PASS [sensor.adxl345.burst_fifo|source=firmware] ADXL345',
            'PASS [sensor.mpu6050.burst_14b|source=firmware] MPU6050',
            'PASS [sensor.i2c2.stop_reread|source=firmware] STOP',
            'PASS [sensor.i2c2.short_read_recovery|source=firmware] SHORT',
            'PASS [sensor.tmp102.threshold_writeback|source=firmware] WRITEBACK',
            'PASS [sensor.register.dedup_read|source=derived] DEDUP',
        ]
        ok_res = check_industrial.evaluate_case_log('sensor-burst', 0, good_lines, sensor_spec)
        self.assertTrue(ok_res['ok'], ok_res)
        self.assertEqual(ok_res['pass_count'], 8)
        self.assertFalse(ok_res['legacy_mode'])

        # 1. 人为删除一条断言 -> 漏跑必须失败
        missing_res = check_industrial.evaluate_case_log('sensor-burst', 0, good_lines[:-1], sensor_spec)
        self.assertFalse(missing_res['ok'])
        self.assertEqual(missing_res['missing_ids'], ['sensor.register.dedup_read'])

        # 2. 重复 ID -> 必须失败
        dup_res = check_industrial.evaluate_case_log('sensor-burst', 0, good_lines + [good_lines[1]], sensor_spec)
        self.assertFalse(dup_res['ok'])
        self.assertEqual(dup_res['duplicate_ids'], ['sensor.tmp102.temp_and_cfg'])

        # 3. 模型代跑（要求 firmware 但实际标注 panel）-> 必须失败
        spoofed = list(good_lines)
        spoofed[1] = 'PASS [sensor.tmp102.temp_and_cfg|source=panel] TMP102'
        spoof_res = check_industrial.evaluate_case_log('sensor-burst', 0, spoofed, sensor_spec)
        self.assertFalse(spoof_res['ok'])
        self.assertTrue(spoof_res['source_mismatches'])

        # 4. 超时（rc=124）-> 必须失败
        timeout_res = check_industrial.evaluate_case_log('sensor-burst', 124, good_lines, sensor_spec)
        self.assertFalse(timeout_res['ok'])
        self.assertEqual(timeout_res['status'], 'TIMEOUT')

        # 5. 返回空结果 -> 必须失败
        empty_res = check_industrial.evaluate_case_log('sensor-burst', 0, [], sensor_spec)
        self.assertFalse(empty_res['ok'])
        self.assertIn('empty_pass_results', empty_res['errors'])

    def test_pilot_edge_distinguishes_firmware_vs_panel(self):
        edge_spec = self.specs['edge']
        lines = [
            'PASS [edge.f407.usart2_echo|source=firmware] F407 回显',
            'PASS [edge.motor.steady_state|source=panel] 稳态',
            'PASS [edge.audio.inmp441_fft|source=panel] FFT',
            'PASS [edge.mqtt.offline_buffer|source=panel] 离线',
            'PASS [edge.mqtt.reconnect_replay|source=panel] 补传',
        ]
        res = check_industrial.evaluate_case_log('edge', 0, lines, edge_spec)
        self.assertTrue(res['ok'], res)

        # 若固件回显项被模型代跑 -> 必须失败
        bad_lines = list(lines)
        bad_lines[0] = 'PASS [edge.f407.usart2_echo|source=panel] 伪造回显'
        bad_res = check_industrial.evaluate_case_log('edge', 0, bad_lines, edge_spec)
        self.assertFalse(bad_res['ok'])
        self.assertTrue(bad_res['source_mismatches'])

    def test_legacy_text_log_compatibility_and_count_guard(self):
        rs485_spec = self.specs['rs485']
        ok_legacy = [f'PASS 检查 {i}' for i in range(8)]
        res_ok = check_industrial.evaluate_case_log('rs485', 0, ok_legacy, rs485_spec)
        self.assertTrue(res_ok['ok'])
        self.assertTrue(res_ok['legacy_mode'])

        short_legacy = [f'PASS 检查 {i}' for i in range(7)]
        res_short = check_industrial.evaluate_case_log('rs485', 0, short_legacy, rs485_spec)
        self.assertFalse(res_short['ok'])
        self.assertIn('pass_count=7<expected=8', res_short['errors'])

    def test_cli_verify_log_mode(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / 'edge.log'
            log.write_text('\n'.join([
                'PASS [edge.f407.usart2_echo|source=firmware] F407 回显',
                'PASS [edge.motor.steady_state|source=panel] 稳态',
                'PASS [edge.audio.inmp441_fft|source=panel] FFT',
                'PASS [edge.mqtt.offline_buffer|source=panel] 离线',
                'PASS [edge.mqtt.reconnect_replay|source=panel] 补传',
            ]) + '\n', encoding='utf-8')
            proc = subprocess.run(
                [sys.executable, str(SCRIPT_PATH), '--verify-log', 'edge', str(log)],
                capture_output=True, text=True
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            payload = json.loads(proc.stdout)
            self.assertTrue(payload['ok'])

    def test_keil_classroom_manifest_integrity(self):
        keil_path = SOURCE_ROOT / 'Tests/Headless/keil-classroom-manifest.json'
        self.assertTrue(keil_path.exists(), '缺少 keil-classroom-manifest.json')
        keil = json.loads(keil_path.read_text(encoding='utf-8'))
        entries = keil['entries']
        groups = {e['group'] for e in entries}
        self.assertEqual(groups, {'dma', 'uart', 'timer', 'adc', 'storage', 'rtos'})
        aliases = [e['alias'] for e in entries]
        self.assertEqual(len(aliases), len(set(aliases)), 'Keil 清单存在重复别名')
        for e in entries:
            rel = e['relative_path']
            self.assertFalse(rel.startswith('/') or rel.startswith('~') or '..' in rel.split('/'),
                             f'禁止绝对路径或越界路径: {rel}')
            fallback = e.get('public_probe_fallback')
            self.assertTrue(fallback, f'公开 CI 条目缺少等价探针回退: {e["alias"]}')
            self.assertTrue((SOURCE_ROOT / 'Firmware' / fallback).exists(),
                            f'公开等价探针不存在: {fallback}')


if __name__ == '__main__':
    unittest.main()
