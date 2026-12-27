#!/usr/bin/env python3
"""Read-only partition summaries for synthetic SmartLock W25Q images."""
import argparse
from pathlib import Path
import re


SECTOR = 4096
PAGE = 256
MODELS = {1 << n: f"W25Q{1 << (n - 17)}" for n in range(21, 25)}


def parse_regions(specs, size):
    if not specs:
        return [(0, size)]
    regions = []
    for value in specs:
        if not re.fullmatch(r"(?:0[xX][a-fA-F0-9]{1,8}|[0-9]{1,8}):(?:0[xX][a-fA-F0-9]{1,8}|[0-9]{1,8})", value):
            raise ValueError("范围格式为 起始地址:字节数，十六进制数请加 0x。")
        start, length = [int(s, 16 if s.lower().startswith("0x") else 10) for s in value.split(":")]
        if not length or start + length > size:
            raise ValueError("分区为空或超过镜像容量。")
        regions.append((start, start + length))
    regions.sort()
    if any(left[1] > right[0] for left, right in zip(regions, regions[1:])):
        raise ValueError("分区不可重叠。")
    return regions


def read_image(path):
    if (path.suffix.lower() != ".bin" or path.is_symlink() or not path.is_file()
            or path.stat().st_size not in MODELS):
        raise ValueError("请使用完整的 2、4、8 或 16 MiB 普通 .bin 文件。")
    with path.open("rb") as stream:
        data = stream.read(max(MODELS) + 1)
    if len(data) not in MODELS:
        raise ValueError("镜像长度不符。")
    return data


def report(data, specs, before=None):
    if len(data) not in MODELS or (before is not None and len(before) != len(data)):
        raise ValueError("请用相同容量的 W25Q 镜像对照。")
    regions = parse_regions(specs, len(data))
    lines = [f"{MODELS[len(data)]} 教学容量 · {len(data)} B · 页 256 B · 扇区 4096 B",
             "范围（含末地址）\t长度 B\t非 FF 字节\t非空页\t覆盖扇区\t擦除边界\t差异字节"]
    for start, stop in regions:
        occupied = stop - start - data.count(255, start, stop)
        pages = 0
        for page in range(start // PAGE, (stop - 1) // PAGE + 1):
            a, b = max(start, page * PAGE), min(stop, (page + 1) * PAGE)
            pages += data.count(255, a, b) != b - a
        delta = "未对照"
        if before is not None:
            delta = sum(a != b for a, b in zip(memoryview(data)[start:stop], memoryview(before)[start:stop]))
        edge = "对齐" if start % SECTOR == stop % SECTOR == 0 else "与区外共享扇区"
        lines.append(f"0x{start:06X}–0x{stop-1:06X}\t{stop-start}\t{occupied}\t{pages}\t"
                     f"{start//SECTOR}–{(stop-1)//SECTOR}\t{edge}\t{delta}")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="只读查看合成 W25Q 分区，默认整片，不推断课程布局。")
    parser.add_argument("image", type=Path)
    parser.add_argument("--before", type=Path, help="同容量初始镜像，按分区统计差异字节")
    parser.add_argument("--region", action="append", metavar="START:LENGTH", help="可重复，接受十进制或 0x 前缀")
    args = parser.parse_args()
    try:
        print(report(read_image(args.image), args.region, read_image(args.before) if args.before else None))
    except (OSError, ValueError) as error:
        parser.error(str(error) if isinstance(error, ValueError) else "无法读取本地镜像。")


if __name__ == "__main__":
    main()
