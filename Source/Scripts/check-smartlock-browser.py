"""Run the self-contained startup report offline with Playwright and Chromium."""
import argparse
from pathlib import Path
from playwright.sync_api import expect, sync_playwright

REPORT = Path(__file__).resolve().parents[2] / "docs/smartlock/startup.html"


def upload(page, selector, name, contents):
    mime = "text/csv" if name.endswith(".csv") else "text/tab-separated-values"
    page.locator(selector).set_input_files(
        {"name": name, "mimeType": mime, "buffer": contents.encode("utf-8")})


def check_layout(page, width, media):
    page.set_viewport_size({"width": width, "height": 900})
    page.emulate_media(media=media)
    selectors = "body,header,section,.head,.controls,#tracks,#ruler"
    if media == "print":
        selectors += ",.scroll"
    clipped = page.locator(selectors).evaluate_all(
        """nodes => nodes.filter(n => n.scrollWidth > n.clientWidth + 1)
           .map(n => [n.id || n.className || n.tagName, n.scrollWidth, n.clientWidth])""")
    if clipped:
        raise AssertionError((media, width, clipped))


def exercise(page):
    page.set_content(REPORT.read_text(encoding="utf-8"))
    # Use the built-in synthetic data, including long fractional durations and counts.
    current, baseline, trace = page.evaluate("[muxExample(true), muxExample(false), traceExample()]")
    current = current.replace("998000000", "998000001").replace("749250000", "749249999")
    current = current.replace("0/4/0", "123456789/123456789/123456789")
    upload(page, "#file", "current.tsv", current)
    expect(page.locator("#status")).to_contain_text("已载入本地对照表")
    upload(page, "#referenceFile", "base.tsv", baseline)
    expect(page.locator("#timingStatus")).to_contain_text("1 / 1")
    comparison = page.locator("#intervals").inner_text()
    for width in (320, 390, 760, 1280):
        check_layout(page, width, "screen")
    check_layout(page, 600, "print")
    page.emulate_media(media="screen")
    page.click("#openTrace")
    upload(page, "#traceFile", "switch.csv", trace)
    expect(page.locator("#traceStatus")).to_contain_text("本地 CSV")
    for seq in (4, 5):
        page.locator("#events button").nth(seq - 1).click()
        expect(page.locator("#inspect")).to_contain_text(f"#{seq} · 3 ms")
    page.click("#zoomIn")
    page.click("#later")
    page.click("#earlier")
    header, *events, summary = trace.splitlines()
    burst = [events[3 + i % 2].replace(f"change,{4 + i % 2},", f"change,{6 + i},")
             for i in range(32)]
    upload(page, "#traceFile", "overflow.csv", "\n".join(
        [header, *burst, summary.replace(",5,5,0,0,", ",37,32,5,1,")]))
    expect(page.locator("#retention")).to_contain_text("配置未知")
    expect(page.locator("#events button")).to_have_count(32)
    page.click("#fitAll")
    expect(page.locator("#track4 .unknown")).to_be_visible()
    upload(page, "#traceFile", "broken.csv", "broken")
    expect(page.locator("#traceError")).to_contain_text("未替换")
    expect(page.locator("#events button").last).to_have_text("#37")
    for width in (320, 390, 760, 1280):
        check_layout(page, width, "screen")
    check_layout(page, 600, "print")
    expect(page.locator("#traceActions")).to_be_hidden()
    page.emulate_media(media="screen")
    page.click("#back")
    expect(page.locator("#timingStatus")).to_contain_text("1 / 1")
    if page.locator("#intervals").inner_text() != comparison:
        raise AssertionError("返回后双表差异丢失")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium", help="Path to a local Chromium executable")
    args = parser.parse_args()
    with sync_playwright() as runner:
        browser = runner.chromium.launch(executable_path=args.chromium)
        for scheme in ("light", "dark"):
            page = browser.new_page(offline=True, color_scheme=scheme)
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
