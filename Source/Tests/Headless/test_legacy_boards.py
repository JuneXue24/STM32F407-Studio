"""Check command routing without starting Renode. Hardware results are separate."""
from pathlib import Path
import runpy
import subprocess
import sys
import unittest
from unittest.mock import patch


SOURCE = Path(__file__).resolve().parents[2]
SCRIPT = SOURCE / "Scripts/check-legacy-boards.py"


class LegacyBoardCommands(unittest.TestCase):
    def commands(self, *args):
        with patch.object(sys, "argv", [str(SCRIPT), sys.executable, sys.executable, *args]), \
                patch("subprocess.run") as run, patch("builtins.print"):
            runpy.run_path(str(SCRIPT), run_name="__main__")
        for call in run.call_args_list:
            self.assertTrue(call.kwargs["check"])
            self.assertEqual(call.kwargs["cwd"], SOURCE.parent)
        return [call.args[0] for call in run.call_args_list]

    def test_fixtures_and_build_locations(self):
        calls = self.commands()
        builds = [cmd for cmd in calls if cmd[0] == "python3"]
        self.assertEqual(len(builds), 5)
        outputs = {cmd[2] for cmd in builds}
        for _, script, output, source in builds:
            self.assertTrue(script.is_file())
            self.assertTrue(source.is_file())
            self.assertEqual(output.name, source.with_suffix(".elf").name)
            self.assertNotEqual(output.parent, SOURCE / "Firmware")
            self.assertFalse(output.parent.exists())
        for cmd in calls:
            if cmd[0] == "python3":
                continue
            for arg in cmd:
                if isinstance(arg, Path) and arg.suffix == ".elf":
                    self.assertTrue(arg in outputs or arg.is_file(), str(arg))
        self.assertEqual(len(calls) - len(builds), 18)
        self.assertTrue(any("--pages" in cmd for cmd in calls))

    def test_group_selection_and_fail_fast(self):
        calls = self.commands("--group", "examples", "--group", "rtos")
        self.assertEqual([cmd[-1] for cmd in calls], [
            "--peripherals", "--lessons", "--analog", "--freertos", "--task-events",
        ])
        with patch.object(sys, "argv", [str(SCRIPT), sys.executable, sys.executable]), \
                patch("subprocess.run", side_effect=subprocess.CalledProcessError(1, "helper")) as run, \
                patch("builtins.print"), self.assertRaises(subprocess.CalledProcessError):
            runpy.run_path(str(SCRIPT), run_name="__main__")
        run.assert_called_once()


if __name__ == "__main__":
    unittest.main()
