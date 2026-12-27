#!/usr/bin/env python3
"""Test front-view hits on the actual bundled GLB in an offline Chromium tab."""
import argparse
import json
from pathlib import Path
from playwright.sync_api import expect, sync_playwright


SOURCE = Path(__file__).resolve().parents[1]
HTML = SOURCE / "Sources/LabCore/Resources/BoardViewerSmartLock.html"
MODEL = SOURCE.parent / "docs/smartlock/SmartLock.json"


def exercise(page):
    components = json.loads(MODEL.read_text(encoding="utf-8"))["components"]
    keys = {p["title"].split()[-1]: p["positionMM"] for p in components if p["interactionType"] == "touch"}
    if set(keys) != set("123456789*0#"):
        raise AssertionError("expected all 12 pads")
    page.set_content(HTML.read_text(encoding="utf-8"))
    page.wait_for_selector('html[data-ready="true"]')
    canvas = page.locator("canvas")

    def point(key):
        box = canvas.bounding_box()
        scale = min(box["width"]/158, box["height"]/108)
        x, y = keys[key][:2]
        return box["x"] + box["width"]/2 + (x-72.5)*scale, box["y"] + box["height"]/2 + (y-47.5)*scale

    def tap(key):
        page.mouse.click(*point(key))

    panel, digits = page.locator("#key-panel"), page.locator("#key-digits")
    expect(panel).to_be_hidden()
    page.click('[data-pose="front"]')
    tap("7")
    expect(page.locator("#selection")).to_contain_text("TK12")
    expect(digits).to_be_empty()
    page.click("#key-toggle")
    expect(panel).to_be_visible()
    page.fill("#lookup", "TK4")
    page.press("#lookup", "Enter")
    expect(digits).to_have_text("○ ○ ○ ○")
    page.click('[data-pose="front"]')
    page.mouse.move(*point("2"))
    page.mouse.down()
    page.wait_for_timeout(600)
    page.mouse.up()
    expect(page.locator("#key-sample")).to_contain_text("长按")
    expect(digits).to_have_text("● ○ ○ ○")
    for key in "5*580#":
        tap(key)
    expect(page.locator("#key-message")).to_have_text("示例码正确")
    tap("1")
    page.mouse.move(*point("7"))
    page.mouse.down()
    page.mouse.move(*point("9"), steps=3)
    page.mouse.up()
    expect(digits).to_have_text("● ○ ○ ○")
    page.click('[data-pose="front"]')
    for state in ["reset", "absent"]:
        page.select_option("#key-mode", state)
        tap("7")
        expect(digits).to_have_text("○ ○ ○ ○")
        expect(page.locator("#key-sample")).to_contain_text("NACK")
        page.select_option("#key-mode", "normal")
        tap("7")
        expect(page.locator("#key-sample")).to_contain_text("0x0001")
    page.click("#key-reset")
    for width in (320, 390, 740, 1024):
        page.set_viewport_size({"width": width, "height": 740})
        if page.evaluate("document.body.scrollWidth") > width:
            raise AssertionError(f"toolbar overflow at {width}px")
        tap("8")
        expect(page.locator("#key-sample")).to_contain_text("TK7")
        page.click("#key-reset")
    page.click("#key-toggle")
    tap("5")
    expect(panel).to_be_hidden()
    expect(digits).to_have_text("○ ○ ○ ○")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium")
    args = parser.parse_args()
    with sync_playwright() as runner:
        browser = runner.chromium.launch(executable_path=args.chromium)
        page = browser.new_page(offline=True, viewport={"width": 1120, "height": 790})
        page.set_default_timeout(15000)
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.on("request", lambda req: None if req.url.startswith("blob:") else errors.append(req.url))
        exercise(page)
        if errors:
            raise AssertionError(errors)
        print(f"Chromium {browser.version} 3D touch passed · {page.locator('html').get_attribute('data-renderer')}")
        browser.close()


if __name__ == "__main__":
    main()
