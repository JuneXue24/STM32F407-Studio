#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Stable object names keep random compiler temporary names out of the ELF symbol table.
build_probe() {
    local source=$1 name=$2 object=$(basename "$1" .S)
    shift 2
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb "$@" -c "$source" -o "$tmp/$object.o"
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib \
        -Wl,-Ttext=0x08000000,-e,reset,-z,max-page-size=256 \
        "$tmp/$object.o" -o "Sources/LabCore/Resources/$name.elf"
}
echo 'SECTIONS { .text 0x08000000 : { *(.vectors) *(.text*) *(.rodata*) } }' > "$tmp/probe.ld"
build_c_probe() {
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -Os -ffreestanding -Wall -Wextra -Werror \
        -c "Firmware/$1.c" -o "$tmp/$1.o"
    arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib \
        -Wl,-T,"$tmp/probe.ld",-e,reset,-z,max-page-size=256 "$tmp/$1.o" \
        -o "Sources/LabCore/Resources/$2.elf"
}
build_signals() {
    build_probe Tests/Fixtures/SmartLock/Signals.S SmartLockContinuousProbe
    build_probe Tests/Fixtures/SmartLock/Signals.S SmartLockStoppedProbe -DSTOP_EARLY
    build_probe Tests/Fixtures/SmartLock/Signals.S SmartLockMatchedProbe -DMUX_MATCHED
    build_probe Tests/Fixtures/SmartLock/Signals.S SmartLockGPIOProbe -DMUX_GPIO
    build_probe Tests/Fixtures/SmartLock/Signals.S SmartLockMismatchProbe -DMUX_MISMATCH
    build_probe Tests/Fixtures/SmartLock/Signals.S SmartLockSwitchingProbe -DMUX_SWITCH
}
if [[ ${1:-} == --signals-only ]]; then build_signals; exit 0; fi
build_c_probe smartlock-voice SmartLockVoiceProbe
if [[ ${1:-} == --voice-only ]]; then exit 0; fi
build_signals
build_probe Firmware/smartlock-f401.S SmartLockProbe
build_probe Firmware/smartlock-lcd.S SmartLockLCDProbe
build_c_probe smartlock-mg200 SmartLockMG200Probe
build_c_probe smartlock-rc522 SmartLockRC522Probe
build_c_probe smartlock-keypad SmartLockKeypadProbe
build_c_probe smartlock-eeprom SmartLockEEPROMProbe
build_c_probe smartlock-nor SmartLockNORProbe
