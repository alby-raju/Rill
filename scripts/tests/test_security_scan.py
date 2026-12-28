"""Self-tests for the common fail-closed SAST runner, without any downloads."""

import importlib.util
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "security-scan.py"
spec = importlib.util.spec_from_file_location("security_scan", SCRIPT)
scan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scan)


class SecurityScanTests(unittest.TestCase):
    def setUp(self):
        self.files = {"app.py", "tests/check.py"}
        self.report = {
            "version": scan.VERSION,
            "paths": {"scanned": sorted(self.files)},
            "interfile_languages_used": ["Python"],
            "errors": [],
            "skipped_rules": [],
            "results": [],
        }

    def test_fail_on_skips_partial_parses_or_missing_cross_file_analysis(self):
        self.assertEqual(scan.verify(self.report, 0, self.files, "python"), [])
        for changes in (
            {"errors": [{"level": "warn", "type": "PartialParsing"}]},
            {"skipped_rules": ["python.external-execution"]},
            {"paths": {"scanned": ["app.py"]}},
            {"paths": {"scanned": []}},
            {"interfile_languages_used": []},
            {"version": "other"},
        ):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                scan.verify({**self.report, **changes}, 0, self.files, "python")

    def test_findings_expose_only_location_and_rule_and_require_error_exit(self):
        self.report["results"] = [
            {
                "path": "app.py",
                "start": {"line": 6},
                "check_id": "python.external-execution",
                "extra": {"lines": "synthetic value"},
            }
        ]
        self.assertEqual(
            scan.verify(self.report, 1, self.files, "python"),
            [("app.py", 6, "python.external-execution")],
        )
        for status in (0, 2, 3):
            with self.assertRaises(ValueError):
                scan.verify(self.report, status, self.files, "python")

    def test_local_binary_cannot_skip_checksum(self):
        with tempfile.TemporaryDirectory() as folder:
            stage = Path(folder)
            unverified = stage / "unverified"
            unverified.write_bytes(b"synthetic")
            with (
                patch.dict(os.environ, RILL_OPENGREP=str(unverified)),
                patch.object(scan.platform, "system", return_value="Linux"),
                patch.object(scan.platform, "machine", return_value="x86_64"),
                self.assertRaisesRegex(ValueError, "checksum mismatch"),
            ):
                scan.executable(stage)
            self.assertFalse(os.access(stage / "opengrep", os.X_OK))

    def test_cli_exception_requires_secure_default_and_exact_flag_handler(self):
        path = "Sources/RillCLI/Terminal/TerminalTransfer.swift"
        source = (scan.ROOT / path).read_text()
        self.assertEqual(source.count(scan.CLI_FLAG), 1)
        first = source[: source.index(scan.CLI_FLAG)].count("\n") + 5
        self.assertTrue(scan.reviewed_tls(path, first, source))
        self.assertTrue(scan.reviewed_tls(path, first + 1, source))
        self.assertFalse(scan.reviewed_tls(path, first + 2, source))
        self.assertFalse(scan.reviewed_tls("Other.swift", first, source))
        self.assertFalse(scan.reviewed_tls(path, first, source + scan.CLI_FLAG))
        insecure = source.replace('?? "yes"', '?? "no"')
        self.assertFalse(scan.reviewed_tls(path, first, insecure))
