#!/usr/bin/env python3
"""Exercise tick and sequence navigation on all four synthetic FRT1 scenarios."""
import argparse
from pathlib import Path
from playwright.sync_api import expect, sync_playwright


PAGE = Path(__file__).resolve().parents[2] / "docs/smartlock/schedule.html"


def exercise(page, sample, sync, stack, entries):
    page.set_content(PAGE.read_text(encoding="utf-8"))
    click = page.click
    focus = page.locator("#focus")

    def load(data):
        page.locator("#file").set_input_files({"name": "trace.csv", "mimeType": "text/csv", "buffer": data})

    expect(page.locator("#chart .tick")).to_have_count(8)
    page.select_option("#find", "First")
    click("#jump")
    expect(focus).to_contain_text("#6")
    click("#next")
    expect(focus).to_contain_text("Second")
    expect(focus).to_contain_text("12 节拍")
    page.select_option("#axis", "order")
    click("#rows tr:nth-child(2) button")
    expect(focus).to_contain_text("#2")
    load(sample)
    expect(page.locator("#source")).to_contain_text("本地 CSV")
    expect(page.locator("#mode option")).to_have_count(4)
    for mode in ("normal", "inverted", "silent", "stuck"):
        page.select_option("#mode", mode)
        page.select_option("#find", "First")
        click("#jump")
        if mode in ("normal", "inverted"):
            expect(focus).to_contain_text("First")
            click("#again")
            expect(page.locator("#notice")).to_contain_text("此后未记录")
        else:
            expect(page.locator("#notice")).to_contain_text("此场景未记录")
        page.select_option("#find", "Start")
        click("#jump")
        expect(focus).to_contain_text("#1")
        click("#again")
        expect(focus).to_contain_text("Start")
        page.press("#slider", "End")
        expect(page.locator("#next")).to_be_disabled()
        expect(focus).to_contain_text("IDLE")
    page.select_option("#axis", "time")
    load(sample.replace(b"Start,3", b"Start,2", 1))
    expect(page.locator("#error")).to_contain_text("保留当前记录")
    expect(page.locator("#mode")).to_have_value("stuck")
    expect(focus).to_contain_text("IDLE")
    for width in (320, 390, 768, 1280):
        page.set_viewport_size({"width": width, "height": 800})
        if page.evaluate("document.documentElement.scrollWidth") > width:
            raise AssertionError(f"page overflow at {width}px")
    page.set_viewport_size({"width": 320, "height": 800})
    click("#sync-demo")
    if page.evaluate("document.documentElement.scrollWidth") > 320:
        raise AssertionError("sync overflow")
    expect(page.locator("#switches")).to_be_hidden()
    expect(page.locator("#sync-body tr")).to_have_count(11)
    expect(page.locator("#sync-count")).to_contain_text("1 个偏差点")
    click("#sync-fault")
    title = page.locator("#sync-title")
    expect(title).to_contain_text("#4")
    expect(page.locator("#sync-check")).to_contain_text("优先级应为 3")
    click("#sync-prev")
    expect(title).to_contain_text("收到字节")
    click("#sync-next")
    expect(title).to_contain_text("继承优先级")
    if sync:
        load(sync)
        expect(page.locator("#sync-count")).to_contain_text("11 个观察点符合预期")
        expect(page.locator("#sync-fault")).to_be_disabled()
        click("#sync-body tr:last-child button")
        expect(title).to_contain_text("接收超时")
        expect(page.locator("#sync-next")).to_be_disabled()
        load(sync.replace(b"received,42", b"received,999"))
        expect(page.locator("#error")).to_contain_text("保留当前记录")
        expect(title).to_contain_text("接收超时")
        load(sync.replace(b"received,42", b"received,41"))
        expect(page.locator("#sync-count")).to_contain_text("1 个偏差点")
        click("#sync-fault")
        expect(page.locator("#sync-check")).to_contain_text("事件值应为 42")
        load(sample)
        expect(page.locator("#sync")).to_be_hidden()
        expect(page.locator("#mode")).to_have_value("normal")
    click("#stack-demo")
    expect(page.locator("#stack-bars button")).to_have_count(7)
    expect(page.locator("#stack-info")).to_contain_text("#4")
    page.select_option("#unit", "4")
    expect(page.locator("#stack-caption")).to_contain_text("1536 字节")
    click("#stack-bars button:last-child")
    expect(page.locator("#stack-info")).to_contain_text("历史最小剩余 1112 字节")
    if page.evaluate("document.documentElement.scrollWidth") > 320:
        raise AssertionError("stack overflow at 320px")
    if stack:
        load(stack)
        expect(page.locator("#source")).to_contain_text("本地 CSV · 任务栈观察")
        page.select_option("#unit", "1")
        click("#stack-bars button:last-child")
        minimum = int(stack.splitlines()[-1].split(b",")[-1])
        expect(page.locator("#stack-info")).to_contain_text(f"历史最小剩余 {minimum} 字")
        load(stack.replace(b"4,3,384", b"4,2,384"))
        expect(page.locator("#error")).to_contain_text("保留当前记录")
        expect(page.locator("#stack-info")).to_contain_text("#7")
        click("#sync-demo")
        expect(page.locator("#stack")).to_be_hidden()
    click("#entry-demo")
    expect(page.locator("#entries tr")).to_have_count(3)
    page.select_option("#entry-mode", "manual")
    expect(page.locator("#entry-scheduler")).to_contain_text("无符号")
    expect(page.locator("#entry-tasks")).to_contain_text("未命中")
    expect(page.locator("#entry-window")).to_contain_text("人工置高")
    if entries:
        load(entries)
        expect(page.locator("#entries tr")).to_have_count(6)
        click('#entries tr[data-mode="normal"] button')
        expect(page.locator("#entry-tasks")).to_contain_text("Task2")
        expect(page.locator("#entry-tasks")).not_to_contain_text("未命中")
        page.select_option("#entry-mode", "stuck")
        expect(page.locator("#entry-voice")).to_contain_text("反馈模型 1/0")
        expect(page.locator("#entry-tasks")).to_contain_text("后续任务入口不全")
        load(entries.replace(b"1/0", b"1/2", 1))
        expect(page.locator("#error")).to_contain_text("保留当前记录")
        expect(page.locator("#entry-mode")).to_have_value("stuck")
    if page.evaluate("document.documentElement.scrollWidth") > 320:
        raise AssertionError("entry overflow at 320px")
    click("#demo")
    expect(page.locator("#entry")).to_be_hidden()
    expect(page.locator("#stack")).to_be_hidden()
    expect(page.locator("#chart .tick")).to_have_count(8)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    parser.add_argument("--sync", type=Path)
    parser.add_argument("--stack", type=Path)
    parser.add_argument("--entries", type=Path)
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
            exercise(page, args.csv.read_bytes(), args.sync.read_bytes() if args.sync else None,
                     args.stack.read_bytes() if args.stack else None, args.entries.read_bytes() if args.entries else None)
            if errors:
                raise AssertionError(errors)
            print(f"Chromium {browser.version} schedule {scheme} passed")
            page.close()
        browser.close()


if __name__ == "__main__":
    main()
