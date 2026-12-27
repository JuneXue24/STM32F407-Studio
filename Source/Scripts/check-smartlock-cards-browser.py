#!/usr/bin/env python3
"""Exercise card selection and replay of the default synthetic deck export in an offline tab."""
import argparse
from pathlib import Path
from playwright.sync_api import expect, sync_playwright


PAGE = Path(__file__).resolve().parents[2] / "docs/smartlock/cards.html"


def exercise(page, sample):
    page.set_content(PAGE.read_text(encoding="utf-8"))
    click = page.click

    def load(data):
        page.locator("#file").set_input_files({"name": "cards.csv", "mimeType": "text/csv", "buffer": data})

    expect(page.locator("#stages button")).to_have_count(6)
    click("#reset")
    expect(page.locator("#undo")).to_be_disabled()
    for slot, status in [("A", "选卡后休眠"), ("A", "休眠中"), ("-", "空场"), ("A", "选卡后休眠"),
                         ("B", "选卡后休眠"), ("C", "选卡后休眠")]:
        click(f'[data-slot="{slot}"]')
        expect(page.locator("#status")).to_contain_text(status)
    click("#undo")
    expect(page.locator("#command")).to_contain_text("--slots=AA-AB ")
    expect(page.locator("#rows")).to_contain_text("—")
    load(sample)
    expect(page.locator("#source")).to_contain_text("本地换卡 CSV")
    expect(page.locator("#summary")).to_contain_text("9 次扫描 · 4 次选卡")
    click("#scans button:nth-child(3)")
    click("#stages button:nth-child(2)")
    expect(page.locator("#phase")).to_have_text("防冲突")
    expect(page.locator("#rows tr")).to_have_count(20)
    expect(page.locator("#rows")).to_contain_text("0x09 FIFOData")
    expect(page.locator("#rows")).to_contain_text("→")
    for width in [320, 390, 720, 768, 1280]:
        page.set_viewport_size({"width": width, "height": 800})
        if page.evaluate("document.documentElement.scrollWidth") > width:
            raise AssertionError(f"page overflow at {width}px")
    for data in [sample.replace(b"1000,place,0", b"1000,place,1", 1), sample[:-23],
                 sample.replace(b"address,17", b"address,20", 1), b"x" * 2097153]:
        page.evaluate("document.getElementById('error').textContent=''")
        load(data)
        expect(page.locator("#error")).to_contain_text("保留当前内容")
        expect(page.locator("#phase")).to_have_text("防冲突")
    click("#back")
    expect(page.locator("#command")).to_contain_text("--slots=AA-AB ")
    page.evaluate("""for(let i=0;i<40;i++) document.querySelector('[data-slot="B"]').click()""")
    expect(page.locator("#summary")).to_contain_text("32 次扫描")
    expect(page.locator("#deck button:disabled")).to_have_count(4)
    click("#sample")
    expect(page.locator("#summary")).to_contain_text("9 次扫描")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path, help="default check-smartlock-cards.py export")
    parser.add_argument("--chromium")
    args = parser.parse_args()
    sample = args.csv.read_bytes()
    with sync_playwright() as runner:
        browser = runner.chromium.launch(executable_path=args.chromium)
        for scheme in ("light", "dark"):
            page = browser.new_page(offline=True, color_scheme=scheme)
            page.set_default_timeout(5000)
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.on("request", lambda request: errors.append(request.url))
            exercise(page, sample)
            if errors:
                raise AssertionError(errors)
            print(f"Chromium {browser.version} cards {scheme} passed")
            page.close()
        browser.close()


if __name__ == "__main__":
    main()
