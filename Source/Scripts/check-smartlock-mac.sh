#!/bin/bash
# Run from a disposable checkout. Keep the testable Release configuration out of distribution.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 3 ]]; then
    echo "用法: bash Scripts/check-smartlock-mac.sh Debug|Release [panels|c02|c04|nor|voice|mux|finger|reader|keys] [Renode.app]" >&2
    exit 64
fi
config=$1
scenario=${2:-panels}
case "$config" in Debug|Release) ;; *) echo "请选择 Debug 或 Release" >&2; exit 64 ;; esac
unset STUDIO_SMARTLOCK_RENODE STUDIO_SMARTLOCK_EEPROM STUDIO_SMARTLOCK_NOR_RENODE STUDIO_SMARTLOCK_VOICE_RENODE STUDIO_UI_CHECK STUDIO_CHECK_STARTUP_TABLE
unset STUDIO_CHECK_TRACE_PANELS STUDIO_SMARTLOCK_PROBE_RENODE STUDIO_SMARTLOCK_PROBE
case "$scenario" in
    panels) [[ $# -le 2 ]] || exit 64 ;;
    c02|c04|nor|voice|mux|finger|reader|keys)
        [[ $# == 3 && -d "$3" ]] || { echo "请指定 Renode.app 目录" >&2; exit 64; }
        engine=$(cd "$3" && pwd -P)
        if [[ "$scenario" == mux || "$scenario" == finger || "$scenario" == reader || "$scenario" == keys ]]; then
            export STUDIO_SMARTLOCK_PROBE_RENODE="$engine" STUDIO_SMARTLOCK_PROBE="$scenario"
        elif [[ "$scenario" == nor ]]; then
            export STUDIO_SMARTLOCK_NOR_RENODE="$engine"
        elif [[ "$scenario" == voice ]]; then
            export STUDIO_SMARTLOCK_VOICE_RENODE="$engine"
        else
            export STUDIO_SMARTLOCK_RENODE="$engine" STUDIO_SMARTLOCK_EEPROM="$scenario"
        fi ;;
    *) echo "检查场景应为 panels、c02、c04、nor、voice、mux、finger、reader 或 keys" >&2; exit 64 ;;
esac
cd "$(dirname "$0")/.."
base=$(cd "${STUDIO_CHECK_OUTPUT:-${TMPDIR:-/tmp}}" && pwd -P)
run=$(mktemp -d "$base/Studio-Mac.XXXXXXXX")
export LLVM_PROFILE_FILE="$run/coverage-%p.profraw"
echo "本次独立验收目录 $run"
trap 'code=$?; echo "$code" >"$run/exit"; echo "Mac 验收退出 $code · $run"' EXIT
xcodebuild -version
sw_vers
xcodebuild -scheme STM32VirtualLab-Package -destination "platform=macOS,arch=$(uname -m)" \
    -configuration "$config" -derivedDataPath "$run/Data" -resultBundlePath "$run/Suite.xcresult" \
    -disableAutomaticPackageResolution -jobs 4 CODE_SIGN_IDENTITY=- ENABLE_TESTABILITY=YES test \
    >"$run/build.log" 2>&1 || { code=$?; tail -n20 "$run/build.log"; exit "$code"; }
xcrun xcresulttool get test-results summary --path "$run/Suite.xcresult" >"$run/summary.json"
LAB_BIN_DIR="$run/Data/Build/Products/$config" bash Scripts/package-app.sh "$run/app"
app="$run/app/STM32F407 Studio.app"
codesign --verify --deep --strict "$app"
mkdir -p "$run/home" "$run/config" "$run/cache"
scripts="$PWD/Scripts"
cd "$run"
STUDIO_CHECK_PROJECT_DIR="$run" CFFIXED_USER_HOME="$run/home" XDG_CONFIG_HOME="$run/config" XDG_CACHE_HOME="$run/cache" \
    STUDIO_CHECK_STORAGE_PANELS=1 bash "$scripts/smoke-ui.sh" "$app" | tee "$run/desktop.log"

expect_count() {
    local found
    found=$(grep -cF "$1" "$run/desktop.log" || true)
    if [[ "$found" != "$2" ]]; then
        echo "检查项目 $1 实际 $found 次，预期 $2 次" >&2
        return 1
    fi
}
expect_count 'UI_CHECK_OK' 2
expect_count 'F401 输入时间轴回放与边界' 2
expect_count 'F401 输入时间轴跨窗口保留与错配拒绝' 2
expect_count "F401 六型号工程逐字节复核" 2
expect_count "F401 批量编辑、撤销与异常控制" 2
expect_count 'F401 教学跟踪多选面板取消' 2
expect_count 'F401 切入节拍差异与原序号' 2
expect_count 'F401 教学示例与跨场景跳转' 2
expect_count 'F401 返回教学跟踪表单' 2
expect_count 'F401 系统导入面板取消' 2
expect_count 'F401 系统另存面板取消' 2
case "$scenario" in
    c02) expect_count 'F401 工程首次输入' 2; expect_count 'F401 CPU ·' 14; expect_count 'F401 掉电后复查' 2 ;;
    c04) expect_count 'F401 工程首次输入' 2; expect_count 'F401 CPU ·' 18; expect_count 'F401 掉电后复查' 4; expect_count '写周期内掉电 · 7 ms' 2 ;;
    nor) expect_count 'F401 工程首次输入' 8; expect_count 'F401 SPI1 W25Q' 16 ;;
    mux) expect_count 'F401 探针 mux ·' 12 ;;
    finger) expect_count 'F401 探针 finger ·' 10 ;;
    keys|reader) expect_count "F401 探针 $scenario ·" 8 ;;
    voice) expect_count 'F401 NV400F 反馈与命令 ·' 8 ;;
esac
