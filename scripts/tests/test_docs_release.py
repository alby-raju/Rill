"""Offline checks for the published download block."""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("docs_release", ROOT / "scripts/docs_release.py")
docs_release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(docs_release)


class PublishedDownloads(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.path = self.root / "README.md"
        self.original = (ROOT / "README.md").read_text()
        self.path.write_text(self.original)
        self.release = {
            "tag_name": "v3.4.5",
            "published_at": "2026-01-01T00:00:00Z",
            "draft": False,
            "prerelease": False,
            "assets": [
                {"name": "Rill-3.4.5-arm64.dmg", "state": "uploaded"},
                {"name": "RillCLI-3.4.5-arm64.zip", "state": "uploaded"},
            ],
        }
        self.source = '    public static let number = "3.4.5"\n    public static let build = "42"\n'
        self.manifest = "platforms: [.macOS(.v26)]"
        mock = patch.object(docs_release.subprocess, "check_output", side_effect=self.api)
        self.gh = mock.start()
        self.addCleanup(mock.stop)

    def api(self, command, **kwargs):
        self.assertEqual(command[:4], ["gh", "api", "--hostname", "github.com"])
        repo = "repos/alby-raju/Rill"
        if command[4] == repo + "/releases/latest":
            return json.dumps(self.release)
        self.assertEqual(command[5:], ["-H", "Accept: application/vnd.github.raw+json"])
        return {
            repo + "/contents/Sources/RillCore/Support/RillVersion.swift?ref=v3.4.5": self.source,
            repo + "/contents/Package.swift?ref=v3.4.5": self.manifest,
        }[command[4]]

    def test_only_the_marked_block_uses_the_tagged_build(self):
        rendered = docs_release.render(self.root)[self.path]
        self.assertEqual(self.path.read_text(), self.original)
        self.assertIn("Rill 3.4.5 · Build 42", rendered)
        self.assertIn("macOS 26 or later", rendered)
        for asset in self.release["assets"]:
            self.assertIn("/download/v3.4.5/" + asset["name"], rendered)
        self.assertIn("/releases/tag/v3.4.5", rendered)
        self.assertEqual(
            rendered.partition(docs_release.START)[0],
            self.original.partition(docs_release.START)[0],
        )
        self.assertEqual(
            rendered.partition(docs_release.END)[2], self.original.partition(docs_release.END)[2]
        )
        self.path.write_text(rendered)
        self.assertEqual(docs_release.render(self.root)[self.path], rendered)

    def test_reject_unpublished_and_invalid_tags_before_source_reads(self):
        for key, value in (
            ("draft", True),
            ("prerelease", True),
            ("published_at", None),
            ("tag_name", "v3.4.5-dev.1"),
            ("tag_name", "v3.4.5&ref=main"),
        ):
            with patch.dict(self.release, {key: value}), self.assertRaises(ValueError):
                docs_release.render(self.root)
            self.assertEqual(self.gh.call_count, 1)
            self.gh.reset_mock()

    def test_require_both_exact_uploaded_assets(self):
        for asset in self.release["assets"]:
            for change in ({"name": "other.zip"}, {"state": "starter"}):
                with patch.dict(asset, change), self.assertRaisesRegex(ValueError, "uploaded"):
                    docs_release.render(self.root)

    def test_reject_source_mismatch_and_unknown_platform(self):
        for key, value in (
            ("source", self.source.replace("3.4.5", "3.4.6")),
            ("source", self.source.replace("42", "0")),
            ("manifest", ""),
        ):
            with patch.object(self, key, value), self.assertRaises(ValueError):
                docs_release.render(self.root)

    def test_markers_must_be_unique_and_ordered(self):
        for text in ("", docs_release.END + docs_release.START, self.original + docs_release.END):
            self.path.write_text(text)
            with self.assertRaisesRegex(ValueError, "release block"):
                docs_release.render(self.root)
        self.gh.assert_not_called()
