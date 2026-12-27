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
