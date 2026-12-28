#!/usr/bin/env python3
"""Synthetic two-page enrollment and factory-reset lesson. Never accepts user images."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile


FIXTURE = Path(__file__).resolve().parents[1] / "Tests/Fixtures/SmartLock/EEPROMRecord.c"
MODES = {"c02": (256, 0x20, 0x28), "c04": (512, 0x120, 0x130)}


def build(root):
    (root / "layout.ld").write_text("SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }\n")
    for action, name in enumerate(("boot", "store", "clear")):
        subprocess.run(["arm-none-eabi-gcc", "-mcpu=cortex-m4", "-mthumb", "-Os", "-ffreestanding",
                        "-Wall", "-Wextra", "-Werror", "-nostdlib", "-ffunction-sections",
                        "-Wl,--gc-sections,-T,layout.ld,-e,reset,-z,max-page-size=256",
                        f"-DLESSON={action}", FIXTURE, "-o", f"{name}.elf"], cwd=root, check=True)


def editor_round_trip(page, source, ready, blank, header, step):
    """Damage one header byte in the editor, then exercise the actual downloaded copy."""
    from playwright.sync_api import expect

    editor = Path(__file__).resolve().parents[2] / "docs/smartlock/eeprom.html"
    page.set_content(editor.read_text(encoding="utf-8"))
    file = page.locator("#file")
    file.set_input_files({"name": "ready.bin", "mimeType": "application/octet-stream", "buffer": bytes(ready)})
    expect(page.locator("#boot")).to_contain_text("0x16 · 写入 0 次")
    page.click("#jump")
    expect(page.locator("#address")).to_have_value(f"{header:03X}")
    page.fill("#byte", "A4")
    page.click("#apply")
    expect(page.locator("#boot")).to_contain_text("0x15 · 写入 0 次")
    damaged = ready.copy()
    damaged[header] = 0xa4
    with page.expect_download() as event:
        page.click("#save")
    event.value.save_as(source)
    if source.read_bytes() != damaged:
        raise ValueError("browser download did not preserve unedited bytes")
    step("editor-boot", "boot", damaged, 0x15, 0)
    page.check("#protect")
    expect(page.locator("#clear")).to_contain_text("0x14 · 写入 0 次")
    step("editor-protected", "clear", damaged, 0x14, 0, protect=True)
    page.uncheck("#protect")
    expect(page.locator("#clear")).to_contain_text("0x13 · 写入 1 次")
    cleared = step("editor-clear", "clear", blank, 0x13, 1)
    page.once("dialog", lambda dialog: dialog.accept())
    file.set_input_files({"name": "after.bin", "mimeType": "application/octet-stream",
                          "buffer": cleared.read_bytes()})
    expect(page.locator("#boot")).to_contain_text("0x10 · 写入 1 次")
    expect(page.locator("#count")).to_contain_text("已改动 0 字节")


def exercise(root, helper, renode, mode, page=None):
    size, header, slot = MODES[mode]
    protected = "protected-c02" if mode == "c02" else "protected"
    # Guards outside the two records must survive even explicit factory reset.
    blank = bytearray([255]) * size
    blank[0], blank[header - 1], blank[slot + 2], blank[-1] = 1, 2, 3, 4
    ready = blank.copy()
    ready[header:header + 2] = bytes([0xa5, 0x5a])
    stored = ready.copy()
    stored[slot:slot + 2] = bytes([0x42, 0xbd])
    corrupt = stored.copy()
    corrupt[slot] ^= 1
    env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTLOCK_")}
    source = root / f"{mode}-0.bin"

    def step(label, program, expected, code, writes, *, cut=None, protect=False):
        nonlocal source
        before = source.read_bytes()
        output = root / f"{mode}-{label}.bin"
        command = [helper, "--smartlock", renode, program + ".elf",
                   "--eeprom", protected if protect else mode,
                   "--eeprom-in", source, "--eeprom-out", output]
        if cut is not None:
            command += ["--eeprom-cut-ms", str(cut)]
        result = subprocess.run(command, cwd=root, env=env, capture_output=True, text=True, timeout=600)
        if result.returncode:
            raise ValueError(f"{label}: CLI {result.returncode} {result.stderr[-400:]}")
        lines = result.stdout.splitlines()
        summary = [line for line in lines if line.startswith("EEPROM ·")]
        tx = [line.rstrip() for line in lines if line.startswith("USART1 TX ")]
        outcome = [line for line in lines if line.startswith("EEPROM 模拟掉电")]
        expected_tx = "USART1 TX 0 B ·" if cut else f"USART1 TX 1 B · {code:02X}"
        expected_cut = [f"EEPROM 模拟掉电 · {cut} ms · 写周期内，丢弃未完成页"] if cut else []
        if (len(summary) != 1 or f"写入 {writes} 次" not in summary[0]
                or not summary[0].endswith(f"写保护拦截 {int(protect)}")
                or tx != [expected_tx] or outcome != expected_cut or "[WARNING]" in result.stdout
                or source.read_bytes() != before or output.read_bytes() != expected):
            raise ValueError(f"{mode} {label} mismatch: {tx} {summary} {outcome}")
        print(f"PASS {mode} · {label} · {writes} commits · {size} bytes checked", flush=True)
        source = output
        return output

    if page is not None:
        editor_round_trip(page, source, ready, blank, header, step)
        return
    source.write_bytes(blank)
    step("protected-boot", "boot", blank, 0x14, 0, protect=True)
    step("initialize", "boot", ready, 0x10, 1)
    step("protected-store", "store", ready, 0x14, 0, protect=True)
    step("interrupted-store", "store", ready, None, 0, cut=1)
    step("empty-slot", "boot", ready, 0x16, 0)
    step("enroll", "store", stored, 0x11, 1)
    step("protected-clear", "clear", stored, 0x14, 0, protect=True)
    step("reboot", "boot", stored, 0x12, 0)
    step("duplicate", "store", stored, 0x12, 0)
    source = root / f"{mode}-damaged.bin"
    source.write_bytes(corrupt)
    step("reject-damaged", "boot", corrupt, 0x15, 0)
    step("interrupted-clear", "clear", ready, None, 1, cut=7)
    step("recover", "boot", ready, 0x16, 0)
    step("clear", "clear", blank, 0x13, 1)
    step("first-again", "boot", ready, 0x10, 1)
    step("enroll-again", "store", stored, 0x11, 1)
    step("full-clear", "clear", blank, 0x13, 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--case", choices=MODES)
    parser.add_argument("--bundled", action="store_true", help="run the three native app resources without compiling")
    parser.add_argument("--editor", action="store_true", help="instead test an offline editor to CLI round trip")
    parser.add_argument("--chromium", help="optional Chromium executable for --editor")
    args = parser.parse_args()
    if args.chromium and not args.editor:
        parser.error("--chromium requires --editor")
    helper, renode = args.helper.resolve(strict=True), args.renode.resolve(strict=True)
    modes = [args.case] if args.case else MODES
    with tempfile.TemporaryDirectory(prefix="smart-records-") as temp:
        root = Path(temp)
        if args.bundled:
            resources = Path(__file__).resolve().parents[1] / "Sources/LabCore/Resources"
            for action in ("boot", "store", "clear"):
                image = resources / f"SmartLockRecord{action.title()}.elf"
                (root / f"{action}.elf").write_bytes(image.read_bytes())
        else:
            build(root)
        if not args.editor:
            for mode in modes:
                exercise(root, helper, renode, mode)
            return
        from playwright.sync_api import sync_playwright
        with sync_playwright() as runner:
            browser = runner.chromium.launch(executable_path=args.chromium)
            for mode in modes:
                page = browser.new_page(offline=True)
                errors = []
                page.on("request", lambda request: errors.append(request.url))
                page.on("pageerror", lambda error: errors.append(str(error)))
                exercise(root, helper, renode, mode, page)
                if errors:
                    raise AssertionError(errors)
                page.close()
                print(f"PASS {mode} · Chromium {browser.version} · downloaded and reopened", flush=True)
            browser.close()


if __name__ == "__main__":
    main()
