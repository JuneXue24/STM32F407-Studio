#!/bin/bash
# Run from any directory. Optional paths must refer to the same user's Keil build.
set -euo pipefail
if (( $# != 2 && $# != 4 )); then
    echo "Usage: $0 /path/to/stm32-lab-check /path/to/Renode.app [project.axf project.hex]" >&2
    exit 2
fi
"$1" --smartlock "$2"
"$1" --smartlock "$2" --lcd
for mode in continuous stopped matched gpio mismatch switching; do
    "$1" --smartlock "$2" --signals "$mode"
done
for mode in normal inverted stuck silent; do
    "$1" --smartlock "$2" --voice "$mode"
done
for mode in normal absent stale checksum timeout; do
    "$1" --smartlock "$2" --mg200 "$mode"
done
for mode in card absent bcc timeout; do
    "$1" --smartlock "$2" --rc522 "$mode"
done
for mode in sweep combo absent lesson; do
    "$1" --smartlock "$2" --keypad "$mode"
done
for mode in c04 c02 protected protected-c02 absent; do
    "$1" --smartlock "$2" --eeprom "$mode"
done
for mode in w25q16 w25q32 w25q64 w25q128 absent; do
    "$1" --smartlock "$2" --nor "$mode"
done
if (( $# == 4 )); then
    "$1" --smartlock "$2" "$3" "$4"
fi
