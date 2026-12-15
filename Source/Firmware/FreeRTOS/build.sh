#!/bin/bash
set -euo pipefail
kernel="$(cd "${1:?Pass a FreeRTOS-Kernel V11.1.0 checkout}" && pwd)"
cd "$(dirname "$0")"
port="$kernel/portable/GCC/ARM_CM3"
# ARMv7-M integer-only port on Cortex-M4, no floating point context.
arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -mfloat-abi=soft -Os -ffreestanding \
    -ffunction-sections -fdata-sections -nostartfiles -Wl,--gc-sections -Tflash.ld \
    -I. -I"$kernel/include" -I"$port" main.c StudioTrace.c StudioQueues.c "$kernel/queue.c" \
    "$kernel/tasks.c" "$kernel/list.c" "$port/port.c" -o ../freertos-demo.elf
symbols=$(arm-none-eabi-nm -S ../freertos-demo.elf)
for symbol in studioQueues studioQueueCount studioRuntime studioLoggerWork studioStacks studioBeaconDepth studioBeaconWatermark studioTasks studioRTOS pxCurrentTCB xTickCount uxCurrentNumberOfTasks; do
    grep " $symbol$" <<<"$symbols"
done
