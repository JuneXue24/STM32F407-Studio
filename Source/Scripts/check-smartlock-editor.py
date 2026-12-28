#!/usr/bin/env python3
"""Exercise the standalone EEPROM editor using synthetic in-memory files."""
import argparse
from pathlib import Path
from playwright.sync_api import expect, sync_playwright


HTML = Path(__file__).resolve().parents[2] / "docs/smartlock/eeprom.html"


def load(page, payload):
    page.locator("#file").set_input_files({"name": "test.bin", "mimeType": "application/octet-stream",
                                            "buffer": payload})


def download(page, expected):
    with page.expect_download() as event:
        page.click("#save")
    result = event.value
    if not result.suggested_filename.endswith("-copy.bin") or result.path().read_bytes() != expected:
        raise AssertionError("downloaded image differs from edited bytes")


def prediction(page):
    # Compare the two records independently. Protected writes fail only when attempted.
    for size, marker, slot in [(256, 0x20, 0x28), (512, 0x120, 0x130)]:
        data = bytearray([255]) * size
        data[0], data[-1] = 0x55, 0xaa
        load(page, bytes(data))
        expect(page.locator("#marker")).to_contain_text(f"0x{marker:03X}")
        expect(page.locator("#slot")).to_contain_text(f"0x{slot:03X}")
        expect(page.locator("#boot")).to_contain_text("0x10 · 写入 1 次")
        expect(page.locator("#store")).to_contain_text("0x15 · 写入 0 次")
        page.check("#protect")
        expect(page.locator("#boot")).to_contain_text("0x14 · 写入 0 次")
        expect(page.locator("#clear")).to_contain_text("0x13 · 写入 0 次")
        data[marker:marker+2] = bytes.fromhex("a55a")
        load(page, bytes(data))
        expect(page.locator("#protect")).not_to_be_checked()
        expect(page.locator("#boot")).to_contain_text("0x16")
        expect(page.locator("#store")).to_contain_text("0x11 · 写入 1 次")
        data[slot:slot+2] = bytes.fromhex("42bd")
        load(page, bytes(data))
        expect(page.locator("#boot")).to_contain_text("0x12")
        expect(page.locator("#clear")).to_contain_text("0x13 · 写入 2 次")
        page.click("#slot-jump")
        expect(page.locator("#address")).to_have_value(f"{slot:03X}")
        page.fill("#byte", "43")
        page.click("#apply")
        expect(page.locator("#state")).to_contain_text("内容异常")
        expect(page.locator("#boot")).to_contain_text("0x15")
        expect(page.locator("#store")).to_contain_text("0x15")
        page.check("#protect")
        expect(page.locator("#clear")).to_contain_text("0x14 · 写入 0 次")
        expect(page.locator("#boot")).to_contain_text("0x15")
        damaged = data.copy()
        damaged[slot] = 0x43
        download(page, bytes(damaged))
        page.click("#undo")
        expect(page.locator("#state")).to_contain_text("已有示例记录")
        expect(page.locator("#store")).to_contain_text("0x12")
        download(page, bytes(data))


def mirror(page):
    page.click("#mirror summary")
    for chip, size, first, second in [("c02", 256, 64, 72), ("c04", 512, 320, 336)]:
        page.click("#"+chip)
        expect(page.locator("#mirror-inspect")).to_contain_text("0x30")
        page.click("#mirror-cut")
        expect(page.locator("#mirror-inspect")).to_contain_text("0x33")
        expect(page.locator("#mirror-repair")).to_contain_text("0x35")
        page.check("#protect")
        expect(page.locator("#mirror-repair")).to_contain_text("0x39")
        expected = bytearray([255]) * size
        expected[first:first+8] = bytes.fromhex("D1 25 80 07 12 34 56 78")
        download(page, bytes(expected))
        page.click("#mirror-conflict")
        expect(page.locator("#mirror-repair")).to_contain_text("0x38")
        expect(page.locator("#protect")).not_to_be_checked()
        expected[second:second+8] = bytes.fromhex("D1 25 80 08 20 26 12 28")
        page.click("#backup-jump")
        expect(page.locator("#address")).to_have_value(f"{second:03X}")
        page.click("#primary-jump")
        expect(page.locator("#address")).to_have_value(f"{first:03X}")
        page.fill("#byte", "D0")
        page.click("#apply")
        expect(page.locator("#mirror-repair")).to_contain_text("0x36")
        page.once("dialog", lambda dialog: dialog.dismiss())
        page.click("#mirror-cut")
        expect(page.locator("#mirror-repair")).to_contain_text("0x36")
        page.click("#undo")
        expect(page.locator("#mirror-repair")).to_contain_text("0x38")
        download(page, bytes(expected))


def cycle(page):
    page.click("#cycle summary")
    for chip, size, width in [("c02", 256, 8), ("c04", 512, 16)]:
        page.click("#"+chip)
        page.select_option("#payload", "pair")
        page.select_option("#condition", "reset")
        page.click("#page-edge")
        expect(page.locator("#address")).to_have_value(f"{width-1:03X}")
        expect(page.locator("#cycle-path")).to_contain_text("回绕 1 次")
        page.select_option("#elapsed", "-1")
        expect(page.locator("#cycle-result")).to_contain_text("未收到 STOP")
        page.select_option("#elapsed", "4999")
        expect(page.locator("#cycle-apply")).to_be_disabled()
        expect(page.locator("#cycle-result")).to_contain_text("写周期未结束")
        page.select_option("#elapsed", "5000")
        expect(page.locator("#cycle-result")).to_contain_text("写周期完成")
        page.select_option("#condition", "wp")
        expect(page.locator("#cycle-result")).to_contain_text("写保护拦截")
        expect(page.locator("#cycle-apply")).to_be_disabled()
        page.select_option("#condition", "reset")
        page.click("#cycle-apply")
        expected = bytearray([255]) * size
        expected[width-1], expected[0] = 0x12, 0x34
        download(page, bytes(expected))
        expect(page.locator("#cycle-apply")).to_be_disabled()
        page.click("#undo")
        download(page, bytes([255]) * size)
        page.select_option("#payload", "long")
        expect(page.locator("#cycle-grid > div")).to_have_count(width)
        page.click("#cycle-apply")
        expected = bytearray([255]) * size
        for i in range(18):
            expected[(width-1+i) % width] = i
        download(page, bytes(expected))
        page.click("#undo")


def exercise(page):
    page.set_content(HTML.read_text(encoding="utf-8"))
    expect(page.locator("#rows tr")).to_have_count(32)
    expect(page.locator("#rows button")).to_have_count(256)
    page.click("#c04")
    expect(page.locator("#rows button")).to_have_count(512)
    page.click("#jump")
    expect(page.locator("#address")).to_have_value("120")
    page.fill("#byte", "G0")
    page.click("#apply")
    expect(page.locator("#error")).to_contain_text("两位")
    page.fill("#byte", "ab1")
    page.click("#apply")
    expect(page.locator(".changed")).to_have_count(0)
    page.fill("#address", "200")
    page.click("#go")
    expect(page.locator("#error")).to_contain_text("1FF")
    page.fill("#byte", "ab")
    page.click("#apply")
    expect(page.locator("#error")).to_contain_text("先定位")
    page.fill("#address", "1ff")
    page.press("#address", "Enter")
    page.fill("#byte", "5a")
    page.press("#byte", "Enter")
    expect(page.locator(".changed")).to_have_text("5A")
    page.click("#restore")
    expect(page.locator(".changed")).to_have_count(0)
    page.click("#undo")
    expect(page.locator(".changed")).to_have_count(1)
    page.click("#redo")
    expect(page.locator(".changed")).to_have_count(0)
    page.click("#undo")
    load(page, b"invalid")
    expect(page.locator("#error")).to_contain_text("256 B")
    page.once("dialog", lambda dialog: dialog.dismiss())
    page.click("#c02")
    expect(page.locator("#model")).to_contain_text("512 B")
    download(page, b"\xff" * 511 + b"\x5a")
    page.once("dialog", lambda dialog: dialog.accept())
    sample = bytes(range(256))
    load(page, sample)
    expect(page.locator("#model")).to_contain_text("256 B")
    page.click("#jump")
    expect(page.locator("#marker")).to_contain_text("20 21")
    page.locator('#rows [aria-pressed="true"]').press("ArrowRight")
    expect(page.locator("#address")).to_have_value("021")
    page.fill("#byte", "a5")
    page.click("#apply")
    download(page, sample[:33] + b"\xa5" + sample[34:])
    page.click("#undo")
    download(page, sample)
    load(page, b"\xff" * 512)
    expect(page.locator("#model")).to_contain_text("512 B")
    prediction(page)
    mirror(page)
    cycle(page)
    for width in [320, 390, 860, 1024, 1440]:
        page.set_viewport_size({"width": width, "height": 800})
        if page.evaluate("document.documentElement.scrollWidth") > width:
            raise AssertionError(f"page overflow at width {width}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium")
    args = parser.parse_args()
    with sync_playwright() as runner:
        browser = runner.chromium.launch(executable_path=args.chromium)
        for scheme in ("light", "dark"):
            page = browser.new_page(offline=True, color_scheme=scheme)
            page.set_default_timeout(6000)
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.on("request", lambda request: errors.append(request.url))
            exercise(page)
            if errors:
                raise AssertionError(errors)
            print(f"Chromium {browser.version} {scheme} passed")
            page.close()
        browser.close()


if __name__ == "__main__":
    main()
