#!/usr/bin/env python3
"""在独立 Renode 会话内运行工业外设回归，保留各组输出并汇总失败项。"""
import argparse
import concurrent.futures
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
cases = """rs485 modbus-slave usb-rs485 can usb-can can-node tmp102 ina180 ina219 adxl345
mpu6050 voltage-divider tb6612 dc-motor motor-encoder dc-psu motor-bench w25q128 ext-sram
microsd usb-msc power-cut w5500 eth-phy eth-switch net-assistant mqtt modbus-tcp i2s
inmp441 wm8978 spectrum joint sensor-burst""".split()
fixtures = {'sensor-burst': 'sensor-burst', 'rs485': 'rs485-demo', 'modbus-slave': 'modbus-rtu-demo', 'usb-rs485': 'modbus-rtu-demo',
            'can': 'can-demo', 'usb-can': 'can-demo', 'can-node': 'can-demo'}

def run(case):
    firmware = root / 'Firmware' / (fixtures.get(case, 'board-fixture') + '.elf')
    cmd = [args.helper, args.renode, firmware, '--' + case]
    if case == 'joint':
        cmd.append(root.parent / 'Modules/joint-motor-telemetry.json')
    log = args.logs / (case + '.log')
    with log.open('w') as output:
        try:
            rc = subprocess.run(cmd, stdout=output, stderr=subprocess.STDOUT, timeout=150).returncode
        except subprocess.TimeoutExpired:
            output.write('Timed out\n')
            rc = 124
    lines = log.read_text(errors='replace').splitlines()
    count = sum(s.startswith('PASS ') for s in lines)
    ok = rc == 0 and count > 0
    print('PASS' if ok else 'FAIL', case, count, '' if ok else ' '.join(lines[-2:])[-250:], flush=True)
    return ok

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('renode', type=Path)
    parser.add_argument('--helper', type=Path, default=root / '.build/release/stm32-lab-check')
    parser.add_argument('--logs', type=Path, default=root / '.build/industrial')
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--only', nargs='+', choices=cases)
    args = parser.parse_args()
    args.logs.mkdir(parents=True, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        results = list(pool.map(run, args.only or cases))
    print(f'{sum(results)}/{len(results)}')
    sys.exit(0 if all(results) else 1)
