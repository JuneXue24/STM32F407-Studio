#!/bin/bash
# Build only the three simulation-only F401 teaching programs. Keep object names stable.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
out=Sources/LabCore/Resources
echo 'SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } }' > "$tmp/layout.ld"
index=0
for name in Boot Store Clear; do
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -Os -ffreestanding -Wall -Wextra -Werror \
        -ffunction-sections "-DLESSON=$index" -c Tests/Fixtures/SmartLock/EEPROMRecord.c \
        -o "$tmp/EEPROMRecord.o"
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib \
        -Wl,--gc-sections,-T,"$tmp/layout.ld",-e,reset,-z,max-page-size=256 \
        "$tmp/EEPROMRecord.o" -o "$out/SmartLockRecord$name.elf"
    index=$((index+1))
done
