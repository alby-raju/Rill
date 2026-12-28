"""Exercise the review boundaries without relying on Ruff being installed in every job."""

import importlib.util
import io
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "python_security", ROOT / "scripts/python_security.py"
)
scanner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scanner)


class PythonSecurityTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(workspace.name)
        Path("scripts").mkdir()
        self.script = Path("scripts/validate-release.py")
        self.script.write_text("value = 1\n")

    def check(self, path, source, *positions):
        path.write_text(source)
        findings = [
            {
                "filename": str(path.resolve()),
                "location": {"row": 1, "column": column},
                "code": code,
            }
            for code, column in positions
        ]
        with (
            patch.object(scanner, "_findings", return_value=findings),
            patch("sys.stdout", new=io.StringIO()),
        ):
            scanner.scan([path])

    def test_process_review_is_bound_to_the_call_and_its_path(self):
        line = 'subprocess.check_output(["gh", "api", path], text=True)'
        positions = [("S603", 1), ("S607", 25)]
        self.check(self.script, line + "\nother = 42", *positions)
        with self.assertRaisesRegex(RuntimeError, "S607"):
            self.check(Path("scripts/other.py"), line, *positions)
        changed = line.replace("path]", "private_value]")
        with self.assertRaisesRegex(RuntimeError, "S607") as rejection:
            self.check(self.script, changed, *positions)
        self.assertNotIn("private_value", str(rejection.exception))

    def test_test_expectations_do_not_allow_other_rules_or_production_asserts(self):
        harness = Path("scripts/test-http-terminal.py")
        self.check(harness, "assert result", ("S101", 1))
        with self.assertRaisesRegex(RuntimeError, "S101"):
            self.check(self.script, "assert result", ("S101", 1))
        with self.assertRaisesRegex(RuntimeError, "S307"):
            self.check(harness, "eval(value)", ("S307", 1))

    def test_fixture_credentials_are_exact(self):
        fixture = Path("scripts/tls-fixture.py")
        self.check(fixture, 'token = "fixture-issued-token"', ("S105", 9))
        with self.assertRaisesRegex(RuntimeError, "S105"):
            self.check(fixture, 'token = "replacement"', ("S105", 9))

    def test_unreadable_invalid_or_outside_inventory_fails(self):
        with self.assertRaises(RuntimeError):
            scanner.scan([Path("missing.py")])
        self.script.write_text("private_value = (")
        with self.assertRaisesRegex(RuntimeError, "parse") as rejection:
            scanner.scan([self.script])
        self.assertNotIn("private_value", str(rejection.exception))
        other = Path("other.py")
        other.symlink_to(self.script)
        with self.assertRaises(RuntimeError):
            scanner.scan([other])

    def test_bad_coverage_and_bad_tool_status_cannot_pass(self):
        pin = (ROOT / "requirements-dev.txt").read_text().split("ruff==")[1].splitlines()[0]
        version = subprocess.CompletedProcess([], 0, f"ruff {pin}\n".encode())
        incomplete = subprocess.CompletedProcess([], 0, b"")
        with patch.object(scanner, "_ruff", side_effect=[version, incomplete]):
            with self.assertRaisesRegex(RuntimeError, "coverage"):
                scanner.scan([self.script])
        for status, data in [(1, b"[]"), (0, b"[{}]"), (0, b"invalid"), (0, b"{}")]:
            with self.assertRaises(RuntimeError):
                scanner._report(subprocess.CompletedProcess([], status, data))
