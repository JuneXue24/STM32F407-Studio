#!/bin/bash
set -euo pipefail
app="$1"
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
for appearance in 浅色 深色; do
    "$app/Contents/MacOS/STM32VirtualLab" --studio-ui-check -appearance "$appearance" >"$log" 2>&1 &
    pid=$!
    for _ in {1..55}; do
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep 1
    done
    cat "$log"
    if kill -0 "$pid" 2>/dev/null; then kill "$pid"; exit 1; fi
    wait "$pid"
    grep -q 'UI_CHECK_OK' "$log"
done
