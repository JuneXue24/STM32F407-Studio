#!/bin/bash
set -euo pipefail
case ${3:-} in
    --trace|--sync|--stack|--hold|--suspended) valid=3 ;;
    *) valid=2 ;;
esac
if [[ $# != "$valid" ]]; then
    echo "Usage: $0 /path/to/FreeRTOS-Kernel-V11.1.0 new-output-dir [--trace|--sync|--stack|--hold|--suspended]" >&2
    exit 2
fi
kernel="$(cd "$1" && pwd)"
port="$kernel/portable/GCC/ARM_CM3"
mkdir -- "$2"
out="$(cd "$2" && pwd)"
cd "$(dirname "$0")"
extra=()
if [[ ${3:-} == --trace ]]; then
    extra=(-DSMARTLOCK_TRACE ../FreeRTOS/StudioTrace.c)
elif [[ ${3:-} == --sync ]]; then
    extra=(-DSMARTLOCK_SYNC sync.c "$kernel/event_groups.c")
elif [[ ${3:-} == --stack ]]; then
    extra=(-DSMARTLOCK_STACK stack.c)
elif [[ ${3:-} == --hold ]]; then
    extra=(-DSMARTLOCK_HOLD)
elif [[ ${3:-} == --suspended ]]; then
    extra=(-DSMARTLOCK_SUSPENDED)
fi
arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -mfloat-abi=soft -Os -ffreestanding \
    -ffunction-sections -fdata-sections -nostdlib -Wl,--gc-sections -Tflash.ld \
    -I. -I"$kernel/include" -I"$port" main.c "${extra[@]}" "$kernel/queue.c" "$kernel/tasks.c" \
    "$kernel/list.c" "$port/port.c" -o "$out/teaching.elf"
arm-none-eabi-objcopy -O ihex "$out/teaching.elf" "$out/teaching.hex"
arm-none-eabi-size "$out/teaching.elf"
