#!/bin/bash
set -euo pipefail
app="$1"
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
for appearance in 浅色 深色; do
    echo "Testing $appearance"
    STUDIO_UI_CHECK="$appearance" NSUnbufferedIO=YES "$app/Contents/MacOS/STM32VirtualLab" >"$log" 2>&1 &
    pid=$!
    for _ in {1..48}; do
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep 1
    done
    cat "$log"
    if kill -0 "$pid" 2>/dev/null; then
        sample "$pid" 1 -file "$log.sample" || true
        head -100 "$log.sample" || true
        kill "$pid" || true
        exit 1
    fi
    wait "$pid"
    grep -q 'UI_CHECK_OK' "$log"
done
