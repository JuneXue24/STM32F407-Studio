#!/usr/bin/env python3
"""Exercise offline W25Q comparisons with synthetic CLI probe outputs."""
import argparse
from pathlib import Path
from playwright.sync_api import expect, sync_playwright

PAGE = Path(__file__).resolve().parents[2] / "docs/smartlock/nor.html"


def exercise(page, directory):
    page.set_content(PAGE.read_text(encoding="utf-8"))
    loc, click = page.locator, page.click

    def load(target, data, name="test.bin"):
        loc(target).set_input_files({"name": name, "mimeType": "application/octet-stream", "buffer": data})

    def check_stats(*values):
        expect(loc(".stats strong")).to_have_text([str(value) for value in values])

    def apply(start, length):
        page.fill("#from", start)
        page.fill("#length", length)
        click("#apply")

    check_stats(3, 3, 512, 3, 1)
    click("#diff")
    expect(loc("#inspect")).to_contain_text("0x000FFF")
    click("#diff")
    expect(loc("#inspect")).to_contain_text("0x1FFFFF")
    click("#diff")
    expect(loc("#address")).to_have_value("0x000000")
    click("#sectors button:last-child")
    expect(loc("#next")).to_be_disabled()
    click("#prev")
    expect(loc("#address")).to_have_value("0x1FFE00")
    click("#nonblank")
    expect(loc("#address")).to_have_value("0x1FFFFF")
    for mib in (2, 4, 8, 16):
        size = mib << 20
        payload = (directory / f"w25q{mib*8}.bin").read_bytes()
        if len(payload) != size or payload[0] != 0x5A or payload.count(0xff) != size-1:
            raise ValueError("expected unmodified output from the built-in W25Q probe")
        load("#image", payload)
        expect(loc("#source")).to_contain_text(f"W25Q{mib*8} · {mib} MiB · 未添加初始镜像")
        check_stats(1, 1, size//4096, "—", "—")
        expect(loc("#diff")).to_be_disabled()
        before = bytearray(payload)
        before[4095] = 0x33
        before[4096] = 0x77
        before[-1] = 0
        load("#before", bytes(before))
        check_stats(1, 1, size//4096, 3, 3)
        click("#sectors button:last-child")
        expect(loc("#address")).to_have_value(f"0x{size-1:06X}")
        expect(loc("#inspect")).to_contain_text("00 → FF")
        apply("0xFFF", "2")
        check_stats(0, 0, 2, 2, 2)
        expect(loc("#edge")).to_contain_text("共享")
        expect(loc("#body button")).to_have_count(1)
        click("#body button")
        page.keyboard.press("ArrowRight")
        expect(loc("#inspect")).to_contain_text("0x001000")
        expect(loc("#inspect")).to_contain_text("77 → FF")
        expect(loc("#next")).to_be_disabled()
        click("#diff")
        expect(loc("#address")).to_have_value("0x000FFF")
        apply("0x1000", "0")
        expect(loc("#error")).to_contain_text("选区必须非空")
        check_stats(0, 0, 2, 2, 2)
        click("#whole")
        check_stats(1, 1, size//4096, 3, 3)
        page.fill("#address", str(size-1))
        click("#go")
        expect(loc("#address")).to_have_value(f"0x{size-1:06X}")
        page.fill("#address", str(size))
        click("#go")
        expect(loc("#error")).to_contain_text("地址超出")
        for width in (320, 390, 768, 1280):
            page.set_viewport_size({"width": width, "height": 820})
            if page.evaluate("document.documentElement.scrollWidth") > width:
                raise AssertionError(f"page overflow at {width}px")
    load("#before", bytes(2 << 20))
    expect(loc("#error")).to_contain_text("同容量")
    load("#image", b"wrong")
    expect(loc("#error")).to_contain_text("完整")
    check_stats(1, 1, 4096, 3, 3)
    click("#demo")
    check_stats(3, 3, 512, 3, 1)
    expect(loc("#error")).to_be_empty()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--chromium")
    args = parser.parse_args()
    with sync_playwright() as runner:
        browser = runner.chromium.launch(executable_path=args.chromium)
        for scheme in ("light", "dark"):
            page = browser.new_page(offline=True, color_scheme=scheme)
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.on("request", lambda request: errors.append(request.url))
            page.set_default_timeout(8000)
            exercise(page, args.directory)
            if errors:
                raise AssertionError(errors)
            print(f"PASS Chromium {browser.version} W25Q {scheme}", flush=True)
            page.close()
        browser.close()


if __name__ == "__main__":
    main()
