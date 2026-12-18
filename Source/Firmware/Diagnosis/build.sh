#!/bin/bash
set -euo pipefail
kernel="$(cd "${1:?FreeRTOS-Kernel V10.5.1}" && pwd)"
cd "$(dirname "$0")"
port="$kernel/portable/GCC/ARM_CM3"
arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -mfloat-abi=soft -Os -gdwarf-3 \
    -ffreestanding -ffunction-sections -fdata-sections -nostartfiles -Wl,--gc-sections \
    -fdebug-prefix-map="$kernel"=kernel -fdebug-prefix-map="$PWD"=. -T../FreeRTOS/flash.ld \
    -I. -I"$kernel/include" -I"$port" main.c "$kernel/tasks.c" "$kernel/list.c" \
    "$kernel/queue.c" "$kernel/event_groups.c" "$kernel/portable/MemMang/heap_4.c" "$port/port.c" -o diagnosis-demo.elf
arm-none-eabi-nm -S diagnosis-demo.elf | grep -E 'pxCurrentTCB|lockA|lockB|diagMutexTicks|pxReadyTasksLists|xIdleTaskHandle'
sha256sum diagnosis-demo.elf
