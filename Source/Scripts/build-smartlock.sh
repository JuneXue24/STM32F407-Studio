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
echo 'SECTIONS { .text 0x08000000 : { *(.vectors) *(.text*) *(.rodata*) } }' > "$tmp/probe.ld"
build_c_probe() {
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -Os -ffreestanding -Wall -Wextra -Werror \
        -c "Firmware/$1.c" -o "$tmp/$1.o"
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib \
        -Wl,-T,"$tmp/probe.ld",-e,reset,-z,max-page-size=256 "$tmp/$1.o" \
        -o "Sources/LabCore/Resources/$2.elf"
}
build_c_probe smartlock-voice SmartLockVoiceProbe
if [[ ${1:-} == --voice-only ]]; then exit 0; fi
build_probe smartlock-f401 SmartLockProbe
build_probe smartlock-lcd SmartLockLCDProbe
build_c_probe smartlock-mg200 SmartLockMG200Probe
build_c_probe smartlock-rc522 SmartLockRC522Probe
build_c_probe smartlock-keypad SmartLockKeypadProbe
build_c_probe smartlock-eeprom SmartLockEEPROMProbe
build_c_probe smartlock-nor SmartLockNORProbe
