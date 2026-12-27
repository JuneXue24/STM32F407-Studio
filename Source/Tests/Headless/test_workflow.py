"""Fail early if a workflow edit has not been reviewed against the pinned release gate."""
import hashlib
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[3]


class WorkflowTests(unittest.TestCase):
    def test_reviewed_release_workflow_matches_checkout(self):
        workflow = ROOT / ".github/workflows/instruments.yml"
        gate = ROOT / "Source/Sources/LabCore/OfficialReleaseGovernance.swift"
        pins = re.findall(r'let reviewed = try ReleaseCandidateGate\.sha256\(ofFile: url\) ==\s*"([0-9a-f]{64})"',
                          gate.read_text(encoding="utf-8"))
        self.assertEqual(pins, [hashlib.sha256(workflow.read_bytes()).hexdigest()],
                         "Review triggers, macOS dependency, archive, digest and immutable release steps before repinning")


if __name__ == "__main__":
    unittest.main()
