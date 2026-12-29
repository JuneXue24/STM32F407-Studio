#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
echo 'SECTIONS { .text 0x08000000 : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } /DISCARD/ : { *(.ARM.exidx*) } }' > "$tmp/layout.ld"
clang --target=arm-none-eabi -mcpu=cortex-m4 -mthumb -Os -ffreestanding -Wall -Wextra -Werror \
  -nostdlib -ffunction-sections -fuse-ld=lld -Wl,--gc-sections,-T,"$tmp/layout.ld",-e,reset,-z,max-page-size=256 \
  Tests/Fixtures/SmartLock/PracticeEEPROM.c -o Sources/LabCore/Resources/SmartLockPracticeEEPROM.elf
