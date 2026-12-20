#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
destination="${1:-$root/Build}"
scratch="${LAB_BUILD_DIR:-$root/.build}"
mkdir -p "$destination"
destination="$(cd "$destination" && pwd)"
cd "$root"
version="$(cat VERSION)"
build_number="$(cat BUILD_NUMBER)"
[[ "$build_number" =~ ^[1-9][0-9]*$ ]]
export MACOSX_DEPLOYMENT_TARGET=27.0
if [[ "$(xcrun --sdk macosx --show-sdk-version | cut -d. -f1)" -lt 27 ]]; then
    echo "需要 Xcode 27 或更高版本和 macOS 27 SDK。" >&2
    exit 1
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]

if [[ -n "${LAB_BIN_DIR:-}" ]]; then
    bin="$LAB_BIN_DIR"
else
    build_system="${LAB_SWIFTPM_BUILD_SYSTEM:-native}"
    swift build --build-system "$build_system" -c release --scratch-path "$scratch"
    bin="$(swift build --build-system "$build_system" -c release --scratch-path "$scratch" --show-bin-path)"
fi
app="$(mktemp -d "$destination/.stm32-build.XXXXXXXX")"
trap 'rm -rf -- "$app"' EXIT
bundle="$app/STM32F407 Studio.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$bundle/Contents/Helpers"
install -m 755 "$bin/STM32VirtualLab" "$bundle/Contents/MacOS/STM32VirtualLab"
install -m 755 "$bin/stm32-lab-check" "$bundle/Contents/Helpers/stm32-lab-check"
ditto "$bin/STM32VirtualLab_LabCore.bundle" "$bundle/Contents/Resources/STM32VirtualLab_LabCore.bundle"
install -m 644 Firmware/freertos-demo.elf "$bundle/Contents/Resources/freertos-demo.elf"
install -m 644 Firmware/sync-demo.elf "$bundle/Contents/Resources/sync-demo.elf"
install -m 644 Firmware/diagnosis-demo.elf "$bundle/Contents/Resources/diagnosis-demo.elf"
install -m 644 Firmware/FreeRTOS/LICENSE-FreeRTOS.txt "$bundle/Contents/Resources/LICENSE-FreeRTOS.txt"
install -m 644 Firmware/board-fixture.elf "$bundle/Contents/Resources/board-fixture.elf"
install -m 644 Firmware/peripheral-demo.elf "$bundle/Contents/Resources/peripheral-demo.elf"
install -m 644 Firmware/lesson-demo.elf "$bundle/Contents/Resources/lesson-demo.elf"
install -m 644 Firmware/analog-demo.elf "$bundle/Contents/Resources/analog-demo.elf"
for demo in sensor-burst link407 mini103 rs485-demo modbus-rtu-demo can-demo; do
    install -m 644 "Firmware/$demo.elf" "$bundle/Contents/Resources/$demo.elf"
done
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/flow-demo.elf" Firmware/flow-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/idle-demo.elf" Firmware/idle-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/rates-demo.elf" Firmware/rates-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/tx-gate-demo.elf" Firmware/tx-gate-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/dma-demo.elf" Firmware/dma-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/dma4-demo.elf" Firmware/dma4-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/protect-demo.elf" Firmware/protect-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/nor-demo.elf" Firmware/nor-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/page-demo.elf" Firmware/page-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/erase-demo.elf" Firmware/erase-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/bulk-demo.elf" Firmware/bulk-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/cross-demo.elf" Firmware/cross-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/ack-demo.elf" Firmware/ack-demo.S
python3 Scripts/build-fixture.py "$bundle/Contents/Resources/irq-demo.elf" Firmware/irq-demo.S
python3 Scripts/build-debug-demo.py "$bundle/Contents/Resources/debug-demo.elf"
install -m 644 Firmware/debug-demo.c "$bundle/Contents/Resources/debug-demo.c"
# 离线自检与调试器使用同一套固件和符号。只打包仓库公开样例。
for demo in compat-reg compat-spl compat-hal compat-ll keil-classroom debug-step debug-vars debug-stack debug-hardfault debug-memguard; do
    install -m 644 "Firmware/$demo-demo.elf" "$bundle/Contents/Resources/"
done
for demo in debug-step debug-vars debug-stack debug-hardfault debug-memguard; do
    install -m 644 "Firmware/$demo-demo.c" "$bundle/Contents/Resources/"
done
install -m 644 Tests/Headless/keil-classroom-manifest.json "$bundle/Contents/Resources/"
cp -R ../Modules "$bundle/Contents/Resources/Modules"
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
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleDisplayName</key><string>STM32F407 Studio</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundleExecutable</key><string>STM32VirtualLab</string>
<key>CFBundleIdentifier</key><string>lab.xyd.stm32virtuallab</string>
<key>CFBundleName</key><string>STM32F407 Studio</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build_number</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>lab.xyd.stm32lab</string>
<key>UTTypeDescription</key><string>STM32F407 Studio 实验工程</string>
<key>UTTypeConformsTo</key><array><string>com.apple.package</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>stm32lab</string></array></dict>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>STM32F407 Studio 实验工程</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSItemContentTypes</key><array><string>lab.xyd.stm32lab</string></array>
<key>LSTypeIsPackage</key><true/>
</dict><dict>
<key>CFBundleTypeName</key><string>ARM ELF firmware</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>CFBundleTypeExtensions</key><array><string>axf</string><string>elf</string></array>
</dict></array>
</dict></plist>
PLIST

codesign --force --sign - "$bundle/Contents/Helpers/stm32-lab-check"
# The offline lesson is captured from the same ELF that ships in this app.
# No emulator is required for ordinary local builds.
if [[ -n "${STUDIO_DIAG_RENODE:-}" ]]; then
    sample="$bundle/Contents/Resources/FreeRTOS-Diagnosis.json"
    STUDIO_DIAG_EXPORT="$sample" "$bundle/Contents/Helpers/stm32-lab-check" \
      "$STUDIO_DIAG_RENODE" "$bundle/Contents/Resources/diagnosis-demo.elf" --diagnosis
    test -s "$sample"
fi
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
if [[ -e "$destination/STM32F407 Studio.app" ]]; then
    echo "Output app already exists. Choose a fresh destination." >&2
    exit 1
fi
mv "$bundle" "$destination/STM32F407 Studio.app"
echo "$destination/STM32F407 Studio.app"
