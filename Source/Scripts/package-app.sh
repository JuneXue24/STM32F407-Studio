#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
destination="${1:-$root/Build}"
scratch="${LAB_BUILD_DIR:-$root/.build}"
mkdir -p "$destination"
destination="$(cd "$destination" && pwd)"
cd "$root"

if [[ -n "${LAB_BIN_DIR:-}" ]]; then
    bin="$LAB_BIN_DIR"
else
    build_system="${LAB_SWIFTPM_BUILD_SYSTEM:-native}"
    swift build --build-system "$build_system" -c release --scratch-path "$scratch"
    bin="$(swift build --build-system "$build_system" -c release --scratch-path "$scratch" --show-bin-path)"
fi
app="$(mktemp -d "$destination/.stm32-build.XXXXXXXX")"
trap 'rm -rf -- "$app"' EXIT
bundle="$app/STM32 Virtual Lab.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$bundle/Contents/Helpers"
install -m 755 "$bin/STM32VirtualLab" "$bundle/Contents/MacOS/STM32VirtualLab"
install -m 755 "$bin/stm32-lab-check" "$bundle/Contents/Helpers/stm32-lab-check"
ditto "$bin/STM32VirtualLab_LabCore.bundle" "$bundle/Contents/Resources/STM32VirtualLab_LabCore.bundle"
install -m 644 Firmware/board-fixture.elf "$bundle/Contents/Resources/board-fixture.elf"
install -m 644 Firmware/peripheral-demo.elf "$bundle/Contents/Resources/peripheral-demo.elf"
install -m 644 Firmware/lesson-demo.elf "$bundle/Contents/Resources/lesson-demo.elf"
install -m 644 Firmware/analog-demo.elf "$bundle/Contents/Resources/analog-demo.elf"
iconset="$app/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    doubled=$((size * 2))
    sips -z "$doubled" "$doubled" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
# ICNS accepts PNG images, including the distinct Retina representations.
python3 - "$iconset" "$bundle/Contents/Resources/AppIcon.icns" <<'PYICON'
import pathlib
import struct
import sys

iconset = pathlib.Path(sys.argv[1])
representations = (
    ("icp4", "16x16"), ("ic11", "16x16@2x"),
    ("icp5", "32x32"), ("ic12", "32x32@2x"),
    ("ic07", "128x128"), ("ic13", "128x128@2x"),
    ("ic08", "256x256"), ("ic14", "256x256@2x"),
    ("ic09", "512x512"), ("ic10", "512x512@2x"),
)
chunks = []
for kind, size in representations:
    png = (iconset / f"icon_{size}.png").read_bytes()
    chunks.append(struct.pack(">4sI", kind.encode("ascii"), len(png) + 8) + png)
contents = b"".join(chunks)
pathlib.Path(sys.argv[2]).write_bytes(struct.pack(">4sI", b"icns", len(contents) + 8) + contents)
PYICON
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleDisplayName</key><string>STM32 Virtual Lab</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundleExecutable</key><string>STM32VirtualLab</string>
<key>CFBundleIdentifier</key><string>lab.xyd.stm32virtuallab</string>
<key>CFBundleName</key><string>STM32 Virtual Lab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.6.1</string>
<key>CFBundleVersion</key><string>7</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>ARM ELF firmware</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>CFBundleTypeExtensions</key><array><string>axf</string><string>elf</string></array>
</dict></array>
</dict></plist>
PLIST

codesign --force --sign - "$bundle/Contents/Helpers/stm32-lab-check"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
if [[ -e "$destination/STM32 Virtual Lab.app" ]]; then
    echo "Output app already exists. Choose a fresh destination." >&2
    exit 1
fi
mv "$bundle" "$destination/STM32 Virtual Lab.app"
echo "$destination/STM32 Virtual Lab.app"
