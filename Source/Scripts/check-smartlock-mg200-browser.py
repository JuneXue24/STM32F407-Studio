#!/usr/bin/env python3
"""Exercise the MG200 lesson offline with synthesized data and local example CSVs."""
import argparse
from pathlib import Path
from playwright.sync_api import expect, sync_playwright


DOCS = Path(__file__).resolve().parents[2] / "docs/smartlock"


def load(page, payload):
    page.locator("#file").set_input_files({
        "name": "synthetic.csv", "mimeType": "text/csv", "buffer": payload,
    })


def exercise(page):
    page.set_content((DOCS / "mg200.html").read_text(encoding="utf-8"))
    click = page.click
    state = page.locator("#state")
    last = page.locator("#rows tr:last-child td:last-child")
    expect(state).to_contain_text("模拟库 空")
    expect(page.locator("#capture")).to_be_disabled()
    click("#remove")
    expect(last).to_contain_text("0x90")
    click("#enroll")
    expect(last).to_contain_text("0x94")
    click("#touch")
    click("#capture")
    click("#power")
    expect(state).to_contain_text("采集 0/3")
    for button in ("touch", "capture", "search", "remove", "enroll"):
        expect(page.locator("#" + button)).to_be_disabled()
    click("#power")
    click("#enroll")
    expect(last).to_contain_text("0x94")
    for fault, result in [("normal", "正常应答"), ("stale", "命令不匹配 · 收到 0x51"),
                          ("checksum", "校验错误 · 应为 0x44"), ("timeout", "演示等待 12 ms 超时")]:
        click("#reset")
        page.select_option("#fault", fault)
        for step in range(3):
            click("#touch")
            click("#capture")
            expect(page.locator("#capture")).to_be_disabled()
            expect(state).to_contain_text(f"采集 {step + 1}/3")
            expect(last).to_have_text("正常应答")
            if step < 2:
                click("#touch")
        click("#enroll")
        expect(last).to_contain_text(result)
        expect(page.locator("#capture")).to_be_disabled()
        expect(state).to_contain_text("已有编号 7")
        page.select_option("#fault", "normal")
        click("#enroll")
        expect(last).to_contain_text("0x93")
        click("#power")
        click("#power")
        click("#search")
        expect(last).to_contain_text("0x92")
        click("#touch")
        click("#search")
        expect(last).to_contain_text("匹配 · 编号 7")
        click("#remove")
        click("#search")
        expect(last).to_contain_text("0x92")
    click("#capture")
    expect(state).to_contain_text("采集 1/3")
    load(page, (DOCS / "MG200-stale.csv").read_bytes())
    expect(page.locator("#exercise")).to_be_hidden()
    expect(page.locator("#rows")).to_contain_text("命令不匹配 · 收到 0x51")
    load(page, (DOCS / "MG200-power.csv").read_bytes())
    expect(page.locator("#rows")).to_contain_text("电源切换 · 3/8 B")
    load(page, b"time_us,event,value_hex\n4,rx,0x6C\n")
    expect(page.locator("#error")).to_contain_text("第 2 行")
    load(page, b"x" * 2097153)
    expect(page.locator("#error")).to_contain_text("2 MiB")
    expect(page.locator("#rows")).to_contain_text("0x94")
    click("#back")
    expect(state).to_contain_text("采集 1/3")
    page.evaluate("for(let i=0;i<410;i++) document.getElementById('search').click()")
    expect(page.locator("#count")).to_contain_text("10 / 10")
    expect(page.locator("#rows tr")).to_have_count(40)
    click("#prev")
    expect(page.locator("#count")).to_contain_text("9 / 10")
    click("#next")
    expect(page.locator("#next")).to_be_disabled()
    for width in [320, 390, 768, 1280]:
        page.set_viewport_size({"width": width, "height": 800})
        if page.evaluate("document.documentElement.scrollWidth") > width:
            raise AssertionError(f"page overflow at {width}px")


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
            print(f"Chromium {browser.version} MG200 {scheme} passed")
            page.close()
        browser.close()


if __name__ == "__main__":
    main()
