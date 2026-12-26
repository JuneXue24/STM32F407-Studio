#!/usr/bin/env python3
"""Re-run the older F103/F407 boards alongside the isolated SmartLock checks."""
import argparse
from pathlib import Path
import subprocess
import tempfile


SOURCE = Path(__file__).resolve().parents[1]
FIRMWARE = SOURCE / "Firmware"
FIXTURE = FIRMWARE / "board-fixture.elf"
MINI = FIRMWARE / "mini103.elf"
RTOS = FIRMWARE / "freertos-demo.elf"
GROUPS = ("core", "examples", "storage", "rtos")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("renode", type=Path)
    parser.add_argument("--group", choices=GROUPS, action="append",
                        help="repeat to run several groups, defaults to all")
    args = parser.parse_args()
    helper = args.helper.resolve(strict=True)
    renode = args.renode.resolve(strict=True)
    groups = set(args.group or GROUPS)

    def run(*command):
        print("+", *(str(item) for item in command), flush=True)
        subprocess.run(command, check=True, cwd=SOURCE.parent)

    if "core" in groups:
        run(helper, "--self-test", FIXTURE)
        run(helper, renode, MINI, "--mini103")
        run(helper, renode, FIRMWARE / "f103-peripherals.elf", "--f103-peripherals")
        run(helper, renode, FIXTURE, "--fixture")
        run(helper, renode, FIXTURE, "--instruments")
        run(helper, renode, MINI, "--multi-mcu", FIRMWARE / "link407.elf")
    if "examples" in groups:
        for demo, flag in (("peripheral", "peripherals"), ("lesson", "lessons"), ("analog", "analog")):
            run(helper, renode, FIRMWARE / f"{demo}-demo.elf", "--" + flag)
    if "storage" in groups:
        with tempfile.TemporaryDirectory(prefix="studio-storage-") as directory:
            for demo in ("nor", "protect", "page", "erase", "cross"):
                output = Path(directory) / f"{demo}-demo.elf"
                run("python3", SOURCE / "Scripts/build-fixture.py", output, FIRMWARE / f"{demo}-demo.S")
                run(helper, renode, output, "--pages" if demo == "page" else "--" + demo)
        run(helper, renode, FIXTURE, "--w25q128")
        run(helper, renode, FIXTURE, "--power-cut")
    if "rtos" in groups:
        run(helper, renode, RTOS, "--freertos")
        run(helper, renode, RTOS, "--task-events")


if __name__ == "__main__":
    main()
