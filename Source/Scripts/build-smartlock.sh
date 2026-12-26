#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib \
    -Wl,-Ttext=0x08000000,-e,reset,-z,max-page-size=256 \
    Firmware/smartlock-f401.S -o Sources/LabCore/Resources/SmartLockProbe.elf
