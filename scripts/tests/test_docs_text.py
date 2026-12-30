"""Source-driven guides must preserve the published release history and authored prose."""

import importlib.util
import shutil
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("docs_text", ROOT / "scripts/docs_text.py")
docs_text = importlib.util.module_from_spec(spec)
spec.loader.exec_module(docs_text)


class DocsTextTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        for name in docs_text.INPUTS + docs_text.OUTPUTS:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, path)
        (self.root / docs_text.DISCOVERY).write_text(
            '    static let commandNames = ["doctor", "run",]\n'
        )
        (self.root / docs_text.REFERENCE).write_text(
            "| Goal | Commands |\n|---|---|\n| Check | `doctor`, `run` |\n"
        )
        (self.root / docs_text.VERSION).write_text(
            '    public static let number = "4.5.6"\n'
            '    public static let build = "999"\n'
            "    public static let developmentSequence: Int? = 7\n"
        )

    def test_source_bump_only_changes_managed_lines_and_is_idempotent(self):
        testing = self.root / docs_text.TESTING
        history = "\nPublished Rill 1.1.0 (build 15)\ncd dist/stable/v1.1.0\n"
        testing.write_text(testing.read_text() + history)
        before = {self.root / name: (self.root / name).read_text() for name in docs_text.OUTPUTS}
        result = docs_text.render(self.root)
        self.assertEqual(result.keys(), before.keys())
        for path, text in result.items():
            self.assertEqual(path.read_text(), before[path])
            self.assertEqual(text.count("**Source version** · Rill 4.5.6 (build 999)"), 1)
            self.assertEqual(text.splitlines()[0], before[path].splitlines()[0])
            path.write_text(text)
        self.assertIn("python3 scripts/stable-release.py plan v4.5.6\n", result[testing])
        self.assertIn('".build/development/RillCLI-4.5.6-arm64-development.zip"', result[testing])
        self.assertTrue(result[testing].endswith(history))
        self.assertEqual(docs_text.render(self.root), result)

    def test_missing_or_duplicate_markers_stop_generation(self):
        path = self.root / docs_text.TESTING
        original = path.read_text()
        for marker in ("**Source version**", "stable-release.py plan", "-arm64-development.zip"):
            line = next(line for line in original.splitlines() if marker in line)
            for replacement in ("", line + "\n" + line):
                with self.subTest(marker=marker, replacement=replacement):
                    path.write_text(original.replace(line, replacement))
                    with self.assertRaisesRegex(ValueError, "Expected one line"):
                        docs_text.render(self.root)

    def test_invalid_version_and_build_are_rejected(self):
        path = self.root / docs_text.VERSION
        original = path.read_text()
        for broken in (
            original.replace("4.5.6", "04.5.6"),
            original.replace("999", "0"),
            original * 2,
        ):
            path.write_text(broken)
            with self.assertRaisesRegex(ValueError, "RillVersion.swift"):
                docs_text.render(self.root)

    def test_command_drift_reports_both_names(self):
        path = self.root / docs_text.DISCOVERY
        path.write_text(path.read_text().replace('"doctor"', '"inspect-health"'))
        with self.assertRaisesRegex(ValueError, "Missing .*inspect-health.*obsolete .*doctor"):
            docs_text.render(self.root)

    def test_duplicate_command_is_rejected_even_when_coverage_matches(self):
        path = self.root / docs_text.REFERENCE
        path.write_text(path.read_text().replace("`doctor`", "`doctor`, `doctor`", 1))
        with self.assertRaisesRegex(ValueError, "Duplicate commands .*doctor"):
            docs_text.render(self.root)

    def test_unknown_command_source_or_table_format_fails_closed(self):
        for name, marker in ((docs_text.DISCOVERY, '"doctor"'), (docs_text.REFERENCE, "| Goal |")):
            with self.subTest(name=name):
                path = self.root / name
                original = path.read_text()
                path.write_text(original.replace(marker, "unrecognized"))
                with self.assertRaisesRegex(ValueError, name):
                    docs_text.render(self.root)
                path.write_text(original)
