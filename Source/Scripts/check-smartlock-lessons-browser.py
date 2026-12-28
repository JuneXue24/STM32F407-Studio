#!/usr/bin/env python3
"""Check the SmartLock lesson index and all six bundled examples without networking."""
import argparse
from contextlib import contextmanager
from io import BytesIO
from pathlib import Path
from runpy import run_path
from zipfile import ZipFile

from playwright.sync_api import expect, sync_playwright


PACK = run_path(str(Path(__file__).with_name("pack-smartlock-lessons.py")))
PREFIX = "SmartLock-Lab/"


@contextmanager
def document(browser, scheme, html):
    # Reusing a document would also reuse its content security policy.
    page = browser.new_page(offline=True, color_scheme=scheme)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("request", lambda request: errors.append(request.url))
    try:
        page.set_content(html)
        yield page
    finally:
        page.close()
    if errors:
        raise AssertionError(errors)


def check_index(page, expected):
    links = page.locator("a")
    expect(links).to_have_count(len(expected))
    actual = links.evaluate_all("links => links.map(a => a.getAttribute('href'))")
    if sorted(actual) != sorted(expected):
        raise AssertionError(actual)
    for width in (320, 390, 768, 1200):
        page.set_viewport_size({"width": width, "height": 900})
        if page.evaluate("document.documentElement.scrollWidth") > width:
            raise AssertionError(f"Index overflows at {width}px")


def exercise(browser, scheme, bundle):
    def read(name):
        return bundle.read(PREFIX + name).decode("utf-8")

    def sample(name):
        return {"name": name, "mimeType": "text/csv" if name.endswith(".csv")
                else "application/octet-stream", "buffer": bundle.read(PREFIX + "samples/" + name)}

    pages = [name + ".html" for name in PACK["PAGES"]]
    views = [name + ".html" for name in PACK["VIEWS"]]
    with document(browser, scheme, (PACK["DOCS"] / "lessons.html").read_text(encoding="utf-8")) as page:
        check_index(page, pages + ["../../Source/Sources/LabCore/Resources/" + name for name in views])
    with document(browser, scheme, read("index.html")) as page:
        check_index(page, pages + views)
        expect(page.locator("aside")).to_contain_text("随包样例")
        for name in pages + views:
            if not bundle.getinfo(PREFIX + name).file_size:
                raise AssertionError(f"Empty lesson: {name}")

    with document(browser, scheme, read("eeprom.html")) as page:
        for name, size in (("c02.bin", "256"), ("c04.bin", "512")):
            page.locator("#file").set_input_files(sample(name))
            expect(page.locator("#model")).to_contain_text(size)
            expect(page.locator("#mirror-inspect")).to_contain_text("0x33")

    with document(browser, scheme, read("nor.html")) as page:
        page.locator("#image").set_input_files(sample("after.bin"))
        page.locator("#before").set_input_files(sample("before.bin"))
        expect(page.locator("#source")).to_contain_text("本地镜像 · W25Q16 · 2 MiB · 已对照")
        expect(page.locator("#changes")).to_have_text("3")

    with document(browser, scheme, read("mg200.html")) as page:
        for name, message in (("MG200-stale.csv", "命令不匹配 · 收到 0x51"),
                              ("MG200-power.csv", "电源切换 · 3/8 B")):
            page.locator("#file").set_input_files(sample(name))
            expect(page.locator("#rows")).to_contain_text(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium")
    args = parser.parse_args()
    with ZipFile(BytesIO(PACK["archive"]())) as bundle, sync_playwright() as runner:
        browser = runner.chromium.launch(executable_path=args.chromium)
        for scheme in ("light", "dark"):
            exercise(browser, scheme, bundle)
            print(browser.version, scheme, "8 links, six synthetic samples, no requests")
        browser.close()


if __name__ == "__main__":
    main()
