#!/bin/bash
# Run from any directory. Optional paths must refer to the same user's Keil build.
set -euo pipefail
if (( $# != 2 && $# != 4 )); then
    echo "Usage: $0 /path/to/stm32-lab-check /path/to/Renode.app [project.axf project.hex]" >&2
    exit 2
fi
"$1" --smartlock "$2"
"$1" --smartlock "$2" --lcd
if (( $# == 4 )); then
    "$1" --smartlock "$2" "$3" "$4"
fi
