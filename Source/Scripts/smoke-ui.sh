#!/bin/bash
set -euo pipefail
app="$1"
log="$(mktemp)"
trap 'rm -f "$log" "$log.sample"' EXIT
for appearance in 浅色 深色; do
    echo "Testing $appearance"
    STUDIO_UI_CHECK="$appearance" NSUnbufferedIO=YES "$app/Contents/MacOS/STM32VirtualLab" >"$log" 2>&1 &
    pid=$!
    for _ in {1..120}; do
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep 1
    done
    if kill -0 "$pid" 2>/dev/null; then
        sample "$pid" 1 -file "$log.sample" || true
        if kill -0 "$pid" 2>/dev/null; then
            echo "UI check timed out after 120s ($appearance)"
            cat "$log"
            head -100 "$log.sample" || true
            kill "$pid" || true
            exit 1
        fi
    fi
    status=0
    wait "$pid" || status=$?
    cat "$log"
    if (( status != 0 )); then exit "$status"; fi
    grep -q 'UI_CHECK_OK' "$log"
done
