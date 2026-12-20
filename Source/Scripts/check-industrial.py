#!/usr/bin/env python3
"""在独立 Renode 会话内运行工业外设回归，按预期清单核对用例 ID、来源与条数并汇总失败与未跑项。"""
from __future__ import annotations

import argparse
import concurrent.futures
import json
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
DEFAULT_MANIFEST = root / 'Tests/Headless/industrial-cases.json'
STRUCTURED_PASS_RE = re.compile(r'^PASS \[([^|\]]+)(?:\|source=([a-zA-Z0-9_-]+))?\]\s*(.*)$')

# 默认 34 组工业回归（若未加载清单时的兜底列表）
cases = """rs485 modbus-slave usb-rs485 can usb-can can-node tmp102 ina180 ina219 adxl345
mpu6050 voltage-divider tb6612 dc-motor motor-encoder dc-psu motor-bench w25q128 ext-sram
microsd usb-msc power-cut w5500 eth-phy eth-switch net-assistant mqtt modbus-tcp i2s
inmp441 wm8978 spectrum joint sensor-burst""".split()
fixtures = {'sensor-burst': 'sensor-burst', 'rs485': 'rs485-demo', 'modbus-slave': 'modbus-rtu-demo', 'usb-rs485': 'modbus-rtu-demo',
            'can': 'can-demo', 'usb-can': 'can-demo', 'can-node': 'can-demo'}


def load_manifest(path: Path = DEFAULT_MANIFEST) -> dict:
    return json.loads(path.read_text(encoding='utf-8'))


def case_spec_map(manifest: dict, include_extended: bool = True) -> dict:
    specs = {entry['case']: entry for entry in manifest.get('industrial_cases', [])}
    if include_extended:
        for entry in manifest.get('extended_cases', []):
            specs[entry['case']] = entry
    return specs


def parse_pass_lines(lines: list[str]) -> tuple[list[dict], int]:
    """解析日志中的 PASS 行，同时兼容带 [id|source=...] 的结构化日志与旧纯文本日志。"""
    entries = []
    structured_count = 0
    for line in lines:
        if not line.startswith('PASS '):
            continue
        match = STRUCTURED_PASS_RE.match(line)
        if match:
            structured_count += 1
            entries.append({
                'id': match.group(1),
                'source': match.group(2),
                'message': match.group(3),
                'structured': True,
            })
        else:
            entries.append({
                'id': None,
                'source': None,
                'message': line[5:],
                'structured': False,
            })
    return entries, structured_count


def evaluate_case_log(case_name: str, returncode: int, lines: list[str], spec: dict | None = None) -> dict:
    """按预期清单核对单组回归结果：拦截非零退出、超时、空结果、漏跑 ID、重复 ID、未知 ID 与来源错配。"""
    entries, structured_count = parse_pass_lines(lines)
    pass_count = len(entries)
    errors: list[str] = []
    found_ids = [e['id'] for e in entries if e['id'] is not None]
    seen: set[str] = set()
    duplicate_ids: list[str] = []
    for cid in found_ids:
        if cid in seen and cid not in duplicate_ids:
            duplicate_ids.append(cid)
        seen.add(cid)

    missing_ids: list[str] = []
    unexpected_ids: list[str] = []
    source_mismatches: list[str] = []
    legacy_mode = structured_count == 0

    if returncode == 124:
        errors.append('timeout (rc=124)')
    elif returncode != 0:
        errors.append(f'exit_code={returncode}')

    if pass_count == 0:
        errors.append('empty_pass_results')

    if duplicate_ids:
        errors.append(f'duplicate_ids={",".join(duplicate_ids)}')

    if spec is not None:
        expected_ids = spec.get('expected_ids')
        expected_count = spec.get('expected_pass_count')
        required_sources = spec.get('required_sources', {})
        if expected_ids:
            expected_set = set(expected_ids)
            found_set = set(found_ids)
            missing_ids = [cid for cid in expected_ids if cid not in found_set]
            unexpected_ids = [cid for cid in found_ids if cid not in expected_set]
            if missing_ids:
                errors.append(f'missing_ids={",".join(missing_ids)}')
            if unexpected_ids:
                errors.append(f'unexpected_ids={",".join(unexpected_ids)}')
            for entry in entries:
                cid = entry['id']
                if cid and cid in required_sources:
                    allowed = required_sources[cid]
                    if entry['source'] not in allowed:
                        source_mismatches.append(f'{cid}:got={entry["source"] or "none"},want={"|".join(allowed)}')
            if source_mismatches:
                errors.append(f'source_mismatch={";".join(source_mismatches)}')
        elif expected_count is not None and pass_count < expected_count:
            errors.append(f'pass_count={pass_count}<expected={expected_count}')

    ok = len(errors) == 0
    if returncode == 124:
        status = 'TIMEOUT'
    else:
        status = 'PASS' if ok else 'FAIL'

    return {
        'case': case_name,
        'ok': ok,
        'status': status,
        'returncode': returncode,
        'pass_count': pass_count,
        'driver_source': (spec or {}).get('driver_source', 'unknown'),
        'legacy_mode': legacy_mode,
        'found_ids': found_ids,
        'missing_ids': missing_ids,
        'duplicate_ids': duplicate_ids,
        'unexpected_ids': unexpected_ids,
        'source_mismatches': source_mismatches,
        'errors': errors,
    }


def run_case(case_name: str, args, spec: dict | None) -> dict:
    fw_name = (spec or {}).get('firmware') or (fixtures.get(case_name, 'board-fixture') + '.elf')
    firmware = root / 'Firmware' / fw_name
    cmd = [str(args.helper), str(args.renode), str(firmware), '--' + case_name]
    template = (spec or {}).get('template')
    if template:
        cmd.append(str(root.parent / template))
    elif case_name == 'joint':
        cmd.append(str(root.parent / 'Modules/joint-motor-telemetry.json'))
    log = args.logs / (case_name + '.log')
    with log.open('w', encoding='utf-8') as output:
        try:
            rc = subprocess.run(cmd, stdout=output, stderr=subprocess.STDOUT, timeout=args.timeout).returncode
        except subprocess.TimeoutExpired:
            output.write('Timed out\n')
            rc = 124
    lines = log.read_text(encoding='utf-8', errors='replace').splitlines()
    result = evaluate_case_log(case_name, rc, lines, spec)
    tail = '' if result['ok'] else ('; '.join(result['errors']) + ' | ' + ' '.join(lines[-2:])[-180:])
    mode_tag = '' if not result['legacy_mode'] else '[legacy]'
    print(f"{result['status']} {case_name} {result['pass_count']} ({result['driver_source']}){mode_tag} {tail}".rstrip(), flush=True)
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('renode', type=Path, nargs='?', help='Renode.app 路径（使用 --verify-log 时可省略）')
    parser.add_argument('--helper', type=Path, default=root / '.build/release/stm32-lab-check')
    parser.add_argument('--logs', type=Path, default=root / '.build/industrial')
    parser.add_argument('--manifest', type=Path, default=DEFAULT_MANIFEST)
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--timeout', type=int, default=150)
    parser.add_argument('--only', nargs='+', help='仅运行指定子集（输出将明确列出未跑范围）')
    parser.add_argument('--verify-log', nargs=2, metavar=('CASE', 'LOG_PATH'),
                        help='离线核对单份已有日志是否满足清单预期（不需要 Renode）')
    args = parser.parse_args(argv)

    manifest = load_manifest(args.manifest)
    specs = case_spec_map(manifest, include_extended=True)
    default_cases = [entry['case'] for entry in manifest.get('industrial_cases', [])] or cases

    if args.verify_log:
        case_name, log_path = args.verify_log
        if case_name not in specs:
            print(f'FAIL {case_name} unknown_case_in_manifest', file=sys.stderr)
            return 2
        lines = Path(log_path).read_text(encoding='utf-8', errors='replace').splitlines()
        res = evaluate_case_log(case_name, 0, lines, specs[case_name])
        print(json.dumps(res, ensure_ascii=False, indent=2))
        return 0 if res['ok'] else 1

    if args.renode is None:
        parser.error('必须提供 Renode.app 路径，或使用 --verify-log 离线核对日志。')

    selected = args.only or default_cases
    unknown = [c for c in selected if c not in specs]
    if unknown:
        parser.error(f'未知用例：{", ".join(unknown)}')

    args.logs.mkdir(parents=True, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        results = list(pool.map(lambda c: run_case(c, args, specs.get(c)), selected))

    unrun = [c for c in default_cases if c not in selected]
    passed = sum(1 for r in results if r['ok'])
    summary = {
        'passed': passed,
        'executed': len(results),
        'total_industrial': len(default_cases),
        'unrun': unrun,
        'results': results,
    }
    (args.logs / 'summary.json').write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding='utf-8')
    print(f'{passed}/{len(results)}')
    if unrun:
        print(f'UNRUN ({len(unrun)}): ' + ' '.join(unrun))
    return 0 if passed == len(results) else 1


if __name__ == '__main__':
    sys.exit(main())
