#!/bin/bash
set -euo pipefail
if (( $# != 2 )); then
    echo "Usage: $0 /path/to/FreeRTOS-Kernel-V11.1.0 new-output-dir" >&2
    exit 2
fi
kernel="$(cd "$1" && pwd)"
port="$kernel/portable/GCC/ARM_CM3"
mkdir -- "$2"
out="$(cd "$2" && pwd)"
cd "$(dirname "$0")"
arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -mfloat-abi=soft -Os -ffreestanding \
    -ffunction-sections -fdata-sections -nostdlib -Wl,--gc-sections -Tflash.ld \
    -I. -I"$kernel/include" -I"$port" main.c "$kernel/queue.c" "$kernel/tasks.c" \
    "$kernel/list.c" "$port/port.c" -o "$out/teaching.elf"
arm-none-eabi-objcopy -O ihex "$out/teaching.elf" "$out/teaching.hex"
arm-none-eabi-size "$out/teaching.elf"
