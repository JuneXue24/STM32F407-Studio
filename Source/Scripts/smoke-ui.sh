#!/bin/bash
set -euo pipefail
app="$1"
test -x "$app/Contents/MacOS/STM32VirtualLab" || { echo "未找到可执行工作台" >&2; exit 1; }
# 无桌面时 NSApplication 注册会中止进程。明确报告阻塞，不能计为通过。
swift - <<'SWIFT'
import Foundation
import CoreGraphics
guard CGSessionCopyCurrentDictionary() != nil, CGMainDisplayID() != kCGNullDirectDisplay else {
    FileHandle.standardError.write(Data("UI_CHECK_BLOCKED 缺少桌面会话或主显示器，窗口测试未执行。\n".utf8))
    exit(77)
}
SWIFT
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
