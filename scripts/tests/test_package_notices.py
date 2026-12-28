"""Exercise notice verification without invoking macOS signing or packaging tools."""

import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

with patch.object(sys, "path", [str(Path(__file__).resolve().parents[1]), *sys.path]):
    from package_notices import verify_app_notices, verify_cli_notices


class PackageNoticeTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.app = self.root / "Rill.app"
        self.cli = self.root / "Rill CLI"
        self.app_resources = self.app / "Contents/Resources"
        self.cli_resources = self.cli / "Resources"
        self.app_resources.mkdir(parents=True)
        self.cli_resources.mkdir(parents=True)
        for folder in (self.root, self.app_resources, self.cli, self.cli_resources):
            for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
                (folder / name).write_bytes(name.encode() + b"\n")

    def test_app_and_both_cli_copies_must_match_source_byte_for_byte(self):
        for verify, artifact, folder in (
            (verify_app_notices, self.app, self.app_resources),
            (verify_cli_notices, self.cli, self.cli),
            (verify_cli_notices, self.cli, self.cli_resources),
        ):
            for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
                with self.subTest(folder=folder, name=name):
                    verify(self.root, artifact)
                    notice = folder / name
                    original = notice.read_bytes()
                    notice.write_bytes(original.lower())
                    with self.assertRaisesRegex(ValueError, "differs from source"):
                        verify(self.root, artifact)
                    notice.unlink()
                    with self.assertRaisesRegex(ValueError, "regular notice file"):
                        verify(self.root, artifact)
                    notice.symlink_to(self.root / name)
                    with self.assertRaisesRegex(ValueError, "regular notice file"):
                        verify(self.root, artifact)
                    notice.unlink()
                    notice.write_bytes(original)

    def test_stale_swiftpm_fallback_is_rejected_even_if_primary_copy_matches(self):
        for verify, artifact, directory in (
            (
                verify_app_notices,
                self.app,
                self.app_resources / "Rill_Rill.bundle/Contents/Resources",
            ),
            (verify_cli_notices, self.cli, self.cli_resources / "Rill_Rill.bundle"),
        ):
            with self.subTest(folder=directory):
                directory.mkdir(parents=True)
                for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
                    (directory / name).write_bytes((self.root / name).read_bytes())
                verify(self.root, artifact)
                (directory / "LICENSE").write_bytes(b"stale")
                with self.assertRaisesRegex(ValueError, "differs from source"):
                    verify(self.root, artifact)

    def test_rejects_linked_resource_directories_even_with_matching_contents(self):
        for verify, artifact, folder in (
            (verify_app_notices, self.app, self.app_resources),
            (verify_cli_notices, self.cli, self.cli_resources),
        ):
            with self.subTest(folder=folder):
                folder.rename(folder.with_name("Original"))
                folder.symlink_to("Original", target_is_directory=True)
                with self.assertRaisesRegex(ValueError, "regular directory"):
                    verify(self.root, artifact)

    def test_source_notice_must_also_be_a_regular_file(self):
        source = self.root / "LICENSE"
        source.unlink()
        source.symlink_to(self.app_resources / "LICENSE")
        with self.assertRaisesRegex(ValueError, "regular notice file"):
            verify_cli_notices(self.root, self.cli)
