#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Stable object names keep random compiler temporary names out of the ELF symbol table.
build_probe() {
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -c "Firmware/$1.S" -o "$tmp/$1.o"
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib \
        -Wl,-Ttext=0x08000000,-e,reset,-z,max-page-size=256 \
        "$tmp/$1.o" -o "Sources/LabCore/Resources/$2.elf"
}
build_probe smartlock-f401 SmartLockProbe
build_probe smartlock-lcd SmartLockLCDProbe
arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -Os -ffreestanding -Wall -Wextra -Werror \
    -c Firmware/smartlock-mg200.c -o "$tmp/smartlock-mg200.o"
echo 'SECTIONS { .text 0x08000000 : { *(.vectors) *(.text*) *(.rodata*) } }' > "$tmp/probe.ld"
arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib \
    -Wl,-T,"$tmp/probe.ld",-e,reset,-z,max-page-size=256 "$tmp/smartlock-mg200.o" \
    -o Sources/LabCore/Resources/SmartLockMG200Probe.elf
