"""Generate the standalone STM32F103C8T6 (Blue Pill) GLB and offline viewer.

Dimensions (22.86 x 53.34 x 1.60 mm) and 2x20 600-mil pin headers follow the
standard Blue Pill reference schematic; non-critical passive positions and
silkscreen traces are explicitly marked as approximate.
"""
import argparse
import base64
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter
from mesh import Model, circular, rounded, rotate_poly
from printing import pixel_font, font as f407_font

W_F103 = 22.86
H_F103 = 53.34
THICK_F103 = 1.60
S_F103 = 36  # higher px/mm for compact 22.86 x 53.34 mm board silkscreen legibility

J1_PINS = [
    "VBAT", "PC13", "PC14", "PC15", "PA0", "PA1", "PA2", "PA3", "PA4", "PA5",
    "PA6", "PA7", "PB0", "PB1", "PB10", "PB11", "NRST", "3V3", "GND", "GND",
]
J2_PINS = [
    "PB12", "PB13", "PB14", "PB15", "PA8", "PA9", "PA10", "PA11", "PA12", "PA15",
    "PB3", "PB4", "PB5", "PB6", "PB7", "PB8", "PB9", "5V", "GND", "3V3",
]
SWD_PINS = ["3V3", "PA13", "PA14", "GND"]


def f103_font(mm, family="bold"):
    return pixel_font(max(9, round(S_F103 * mm)), family)


def f103_contacts(image, back):
    mask = Image.new("L", image.size, 0)
    draw = ImageDraw.Draw(mask)

    def shadow(x, y, w, h, level, radius=0.30):
        x += 0.16
        y += 0.24
        draw.rounded_rectangle(
            ((x - w / 2) * S_F103, (y - h / 2) * S_F103, (x + w / 2) * S_F103, (y + h / 2) * S_F103),
            radius=max(1, round(radius * S_F103)),
            fill=level,
        )

    if not back:
        shadow(3.81, 26.67, 2.9, 51.0, 140)
        shadow(19.05, 26.67, 2.9, 51.0, 140)
        shadow(11.43, 2.6, 8.2, 5.6, 150)
        shadow(11.43, 25.0, 10.6, 10.6, 155)
        shadow(11.43, 37.07, 8.2, 5.6, 140)
        shadow(11.43, 44.2, 5.2, 3.8, 145)
        shadow(11.43, 51.4, 10.8, 2.8, 135)
    return Image.composite(
        Image.new("RGB", image.size, "#0b2442"),
        image,
        mask.filter(ImageFilter.GaussianBlur(S_F103 * 0.30)),
    )


def f103_artwork(back):
    w_px = round(W_F103 * S_F103)
    h_px = round(H_F103 * S_F103)
    img = Image.new("RGB", (w_px, h_px), "#143d6b" if back else "#16467a")
    dr = ImageDraw.Draw(img)

    def line(points, fill, width=0.10):
        dr.line([(round(x * S_F103), round(y * S_F103)) for x, y in points], fill, width=max(1, round(width * S_F103)))

    def label(txt, x, y, size=0.88, family="narrow", color="#e6f1fa"):
        dr.text((x * S_F103, y * S_F103), txt, font=f103_font(size, family), fill=color, anchor="mm", stroke_width=0)

    def via(x, y, r=0.18):
        for rad, c in [(r, "#86b5c7"), (r * 0.48, "#123458")]:
            dr.ellipse([(x - rad) * S_F103, (y - rad) * S_F103, (x + rad) * S_F103, (y + rad) * S_F103], fill=c)

    trace = "#1f5894" if not back else "#1d528a"
    if back:
        for i in range(14):
            y = 8.0 + i * 2.8
            line([(4.2, y), (8.4, y), (11.43, y + 1.4), (14.4, y), (18.6, y)], trace, 0.14)
            via(11.43, y + 1.4)
        label("STM32F103C8T6", 11.43, 15.0, 1.45, "bold")
        label("BLUE PILL · MINIMAL", 11.43, 18.2, 0.95, "narrow", "#a9cde8")
        label("ARM Cortex-M3 · 72MHz", 11.43, 21.5, 0.92, "bold", "#cbe2f5")
        label("64KB Flash · 20KB SRAM", 11.43, 24.4, 0.85, "narrow", "#a9cde8")
        label("STM32F407 Studio", 11.43, 35.5, 1.10, "bold")
        label("近似三维模型 · 原理图引脚绑定", 11.43, 38.8, 0.95, "cn", "#a9cde8")
        # Mirror pin labels on the rear so users can inspect solder-side pins.
        for i, name in enumerate(J1_PINS):
            yy = 2.54 + i * 2.54
            label(name, W_F103 - 6.3, yy, 0.72, "narrow", "#d2e7f7")
        for i, name in enumerate(J2_PINS):
            yy = 2.54 + i * 2.54
            label(name, 6.3, yy, 0.72, "narrow", "#d2e7f7")
        return f103_contacts(img, True)

    # Decorative front traces between headers and MCU.
    for i in range(16):
        y = 6.0 + i * 2.54
        line([(4.5, y), (7.0, y), (11.43, 25.0 + (i - 7.5) * 0.45)], trace, 0.12)
        line([(18.3, y), (15.8, y), (11.43, 25.0 + (i - 7.5) * 0.45)], trace, 0.12)

    # Pin silkscreen labels inside the 2x20 headers.
    for i, name in enumerate(J1_PINS):
        yy = 2.54 + i * 2.54
        label(name, 6.35, yy, 0.74, "narrow")
    for i, name in enumerate(J2_PINS):
        yy = 2.54 + i * 2.54
        label(name, 16.51, yy, 0.74, "narrow")

    label("USB", 11.43, 6.4, 0.85, "bold")
    label("PWR", 8.2, 11.3, 0.72, "bold")
    label("PC13", 14.6, 11.3, 0.72, "bold")
    label("8M", 11.43, 17.0, 0.70, "narrow", "#b5d6ef")
    label("BOOT0", 11.43, 33.4, 0.72, "bold")
    label("BOOT1", 11.43, 40.4, 0.72, "bold")
    label("RESET", 11.43, 47.2, 0.76, "bold")
    for idx, swd_name in enumerate(["3V3", "DIO", "CLK", "GND"]):
        label(swd_name, 7.62 + idx * 2.54, 49.4, 0.62, "narrow")
    return f103_contacts(img, False)


def f103_chip_art():
    img = Image.new("RGB", (320, 320), "#2b3540")
    dr = ImageDraw.Draw(img)
    for text, y, sz, color in [
        ("STM32", 118, 52, "#e0edf2"),
        ("F103C8T6", 174, 34, "#c5d8e0"),
        ("CORTEX-M3", 224, 19, "#9db8c4"),
    ]:
        dr.text((160, y), text, font=pixel_font(sz, "bold"), fill=color, anchor="mm")
    dr.ellipse((24, 266, 44, 286), fill="#7c939e")
    return img


def generate_f103():
    m = Model(
        width=W_F103,
        height=H_F103,
        thick=THICK_F103,
        holes=[],
        dimensions_note="Approximate from STM32F103C8T6 Blue Pill reference schematic (22.86 x 53.34 mm)",
    )
    for name, c, metal, rough in [
        ("Laminate", "ab9469", 0.05, 0.84),
        ("Bore", "566e71", 0.26, 0.70),
        ("Tin", "becbd0", 0.42, 0.40),
        ("Brushed alloy", "a9b6bd", 0.50, 0.46),
        ("Rim", "e2e7e5", 0.38, 0.33),
        ("Pin brass", "c9ad72", 0.52, 0.35),
        ("Solder", "a1adb8", 0.50, 0.37),
        ("Mask under pad", "2d5e8c", 0.16, 0.65),
        ("Plastic", "24303a", 0.05, 0.65),
        ("Socket well", "152128", 0.05, 0.80),
        ("IC", "2b3540", 0.04, 0.62),
        ("Ivory", "e4e6d9", 0.02, 0.48),
        ("Sky jumper", "e8c448", 0.04, 0.55),  # classic yellow Blue Pill BOOT jumpers
        ("Capacitor", "bb9d81", 0.04, 0.69),
        ("Indicator", "a4c8c4", 0.04, 0.42),
    ]:
        m.material(name, c, metal, rough)

    m.material("Front print", "ffffff", 0.04, 0.64, f103_artwork(False))
    m.material("Rear print", "ffffff", 0.04, 0.66, f103_artwork(True))
    m.material("MCU marking", "ffffff", 0.03, 0.65, f103_chip_art())
    m.board(corner_radius=1.0, plated_holes=0)

    def solder(x, y, pin=True):
        m.disk(x, y, 0.72, -THICK_F103 - 0.05, -THICK_F103 - 0.006, "Mask under pad", 10)
        bottom = circular(x, y, 0.32, 10)
        base = circular(x, y, 0.58, 10)
        m.walls("Solder", bottom, base, -THICK_F103 - 0.52, -THICK_F103 - 0.05)
        m.face("Solder", [(*p, -THICK_F103 - 0.52) for p in bottom], (0, 0, -1))
        if pin:
            m.box(x, y, 0.42, 0.42, -THICK_F103 - 0.88, -THICK_F103 - 0.38, "Tin")

    def male_header(name, x, y, nx, ny, pitch=2.54, length=6.2):
        m.group = name
        cx = x + (nx - 1) * pitch / 2
        cy = y + (ny - 1) * pitch / 2
        m.box(cx, cy, nx * pitch, ny * pitch, 0.04, 1.80, "Plastic", 0.22, 0.08)
        for i in range(nx):
            for j in range(ny):
                xx = x + i * pitch
                yy = y + j * pitch
                solder(xx, yy)
                m.box(xx, yy, 0.60, 0.60, 1.0, length - 0.45, "Tin")
                base = rounded(xx, yy, 0.60, 0.60, 0)
                tip = rounded(xx, yy, 0.24, 0.24, 0)
                m.walls("Pin brass", base, tip, length - 0.45, length)
                m.face("Pin brass", [(*p, length) for p in tip], (0, 0, 1))

    # 1. Dual 1x20 GPIO headers (600-mil spacing)
    male_header("J1 · GPIO Left", 3.81, 2.54, 1, 20)
    male_header("J2 · GPIO Right", 19.05, 2.54, 1, 20)

    # 2. 4-pin SWD header at bottom
    male_header("SWD · Debug", 7.62, 51.40, 4, 1, length=5.2)

    # 3. Micro-USB connector at top edge
    m.group = "USB · Micro-USB"
    ux, uy = 11.43, 2.60
    m.box(ux, uy, 7.6, 5.2, 0.08, 2.75, "Brushed alloy", 0.35, 0.14)
    m.box(ux, uy - 2.3, 6.4, 0.8, 0.45, 2.35, "Socket well")
    m.box(ux, uy - 1.2, 4.6, 2.6, 1.10, 1.55, "Plastic")
    for i in range(5):
        m.box(ux + (i - 2) * 0.65, uy - 1.5, 0.22, 1.8, 1.56, 1.62, "Pin brass")

    # 4. 45-degree rotated LQFP48 STM32F103C8T6 MCU
    m.group = "U1 · STM32F103C8T6"
    mx, my = 11.43, 25.0
    m.rotated_box(mx, my, 7.0, 7.0, 0.26, 1.56, "IC", angle_deg=45, r=0.25, bevel=0.14)
    top_poly = rotate_poly(rounded(mx, my, 6.5, 6.5, 0), mx, my, 45)
    m.face("MCU marking", [(*p, 1.565) for p in top_poly], (0, 0, 1), [(0, 0), (1, 0), (1, 1), (0, 1)])
    rad = math.radians(45)
    ca, sa = math.cos(rad), math.sin(rad)
    for i in range(12):
        off = (i - 5.5) * 0.50
        for sign in (-1, 1):
            for vertical in (True, False):
                lx = off if vertical else sign * 3.92
                ly = sign * 3.92 if vertical else off
                rx = mx + lx * ca - ly * sa
                ry = my + lx * sa + ly * ca
                pw = 0.22 if vertical else 0.95
                ph = 0.95 if vertical else 0.22
                m.rotated_box(rx, ry, pw, ph, 0.08, 0.34, "Tin", angle_deg=45)

    # 5. BOOT0 / BOOT1 3x2 jumper block with yellow shunts
    male_header("BOOT jumpers", 8.89, 35.80, 3, 2, length=5.2)
    m.group = "BOOT jumpers"
    for row in (0, 1):
        yy = 35.80 + row * 2.54
        m.box(10.16, yy, 4.70, 2.25, 1.90, 5.45, "Sky jumper", 0.22, 0.14)
        m.box(10.16, yy, 2.60, 1.20, 5.455, 5.48, "Plastic", 0.12)

    # 6. Reset button (K1 · RESET -> NRST, key = 5)
    m.group = "K1 · RESET"
    m.extra[m.group] = {"key": 5}
    rx, ry = 11.43, 44.20
    m.box(rx, ry, 4.6, 3.2, 0.10, 0.52, "Plastic", 0.20)
    m.box(rx, ry, 4.1, 2.7, 0.50, 1.45, "Brushed alloy", 0.30, 0.12)
    m.box(rx, ry, 2.2, 1.5, 1.45, 2.35, "Ivory", 0.25, 0.10)

    # 7. Indicators: PWR (L6 · Power) & PC13 (extras.led = 0)
    m.group = "L6 · Power"
    m.box(8.2, 9.5, 1.6, 1.0, 0.05, 0.36, "Tin", 0.06)
    m.box(8.2, 9.5, 1.0, 0.92, 0.36, 0.72, "Indicator", 0.08)

    m.group = "PC13 · LED"
    m.extra[m.group] = {"led": 0}
    m.box(14.6, 9.5, 1.6, 1.0, 0.05, 0.36, "Tin", 0.06)
    m.box(14.6, 9.5, 1.0, 0.92, 0.36, 0.72, "Indicator", 0.08)

    # 8. Crystals, 3.3V LDO regulator and decoupling passives
    m.group = "Crystals and passives"
    # 8 MHz HSE crystal
    m.box(11.43, 14.6, 4.6, 2.1, 0.08, 0.45, "Plastic", 0.30)
    m.box(11.43, 14.6, 4.0, 1.65, 0.45, 1.35, "Rim", 0.55, 0.12)
    # 32.768 kHz LSE crystal
    m.box(7.5, 17.8, 1.8, 3.6, 0.08, 0.92, "Brushed alloy", 0.45, 0.10)
    # 3.3V LDO regulator
    m.box(14.9, 14.6, 2.8, 1.7, 0.10, 0.95, "IC", 0.12, 0.08)
    for dx in (-0.85, 0.0, 0.85):
        m.box(14.9 + dx, 15.75, 0.38, 0.60, 0.05, 0.28, "Tin")
    # Passives
    for px, py in [(8.4, 12.2), (14.4, 12.2), (8.2, 31.8), (14.6, 31.8), (8.2, 41.8), (14.6, 41.8)]:
        m.box(px, py, 1.4, 0.72, 0.04, 0.28, "Tin", 0.04)
        m.box(px, py, 0.88, 0.68, 0.28, 0.58, "Capacitor", 0.05)

    return m.glb()


def build_viewer_html(glb_bytes):
    source = (Path(__file__).parent / "viewer.html").read_text()
    # Customize board-specific chrome, orthographic fit scale, and pick labels for Blue Pill.
    html = source.replace(
        "<title>STM32F407 · 开发板三维查看器</title>",
        "<title>STM32F103C8T6 · 最小系统板三维查看器</title>",
    )
    html = html.replace(
        "<h1>STM32F407</h1><p>信盈达开发板 · 三维查看器</p></div><span class=\"ver\">XYD / V3.2.1</span>",
        "<h1>STM32F103C8T6</h1><p>最小系统板（Blue Pill · 近似建模）· 三维查看器</p></div><span class=\"ver\">F103C8T6 / Blue Pill</span>",
    )
    html = html.replace(
        'aria-label="STM32F407 三维模型。拖动或用方向键旋转，滚轮、双指捏合或加减键缩放，按 0 复位。"',
        'aria-label="STM32F103C8T6 最小系统板三维模型。拖动或用方向键旋转，滚轮、双指捏合或加减键缩放，按 0 复位。"',
    )
    html = html.replace(
        "function cssScale(w,h){return Math.min(w/119,h/135)*zoom}",
        "function cssScale(w,h){return Math.min(w/38,h/68)*zoom}",
    )
    html = html.replace(
        "const names={'PCB':'XYD-DEVB-STM32F407-V3.2.1','RTC battery holder':'RTC 备用电池座','Power switch':'电源开关','Power regulator':'稳压器','Crystals and passives':'晶振与阻容器件','UART1 jumpers':'USART1 跳线','BOOT jumpers':'BOOT 跳线','Power headers':'电源排针','B1 · buzzer':'B1 · 蜂鸣器'};",
        "const names={'PCB':'STM32F103C8T6 最小系统板 (Blue Pill · 近似)','U1 · STM32F103C8T6':'U1 · STM32F103C8T6 (LQFP48)','J1 · GPIO Left':'J1 · 左侧 20 针排针 (VBAT–GND)','J2 · GPIO Right':'J2 · 右侧 20 针排针 (PB12–3V3)','SWD · Debug':'SWD · 4 针调试口 (3V3/PA13/PA14/GND)','USB · Micro-USB':'USB · Micro-USB 接口 (PA11/PA12)','BOOT jumpers':'BOOT0 / BOOT1 跳线','PC13 · LED':'PC13 · 用户指示灯 (低有效)','L6 · Power':'PWR · 电源指示灯','Crystals and passives':'8MHz / 32.768kHz 晶振与阻容'};",
    )
    html = html.replace(
        "const keys=['','K1 · PA0','K2 · PE2','K3 · PE3','K4 · PE4','K5 · NRST'];",
        "const keys=['','','','','','RESET · NRST'];",
    )
    return html.replace("__BOARD_DATA__", base64.b64encode(glb_bytes).decode())


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("output", type=Path)
    dest = ap.parse_args().output
    dest.mkdir(parents=True, exist_ok=True)
    glb = generate_f103()
    (dest / "STM32F103C8T6-BluePill.glb").write_bytes(glb)
    (dest / "BoardViewerF103.html").write_text(build_viewer_html(glb))
