"""Exercise refresh planning and failure handling without network or GUI access."""

import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
with patch.object(sys, "path", [str(ROOT / "scripts"), *sys.path]):
    import refresh_docs as refresh


class RefreshTests(unittest.TestCase):
    def test_narrow_and_shared_changes(self):
        self.assertFalse(
            refresh.screenshots(["Sources/RillCLI/DiscoveryCommands.swift", "docs/WEB.md"])
        )
        version = refresh.screenshots(["Sources/RillCore/Support/RillVersion.swift"])
        self.assertIn("request-templates-dark.png", version)
        self.assertFalse(version & refresh.docs_capture.WEB.keys())
        self.assertEqual(
            refresh.screenshots(
                [
                    "Sources/Rill/Tools/RunnerView.swift",
                    "web/app.css",
                    "Sources/Rill/Resources/Help.json",
                ]
            ),
            {"collection-runner.png"} | refresh.HELP | set(refresh.docs_capture.WEB),
        )
        self.assertEqual(
            refresh.screenshots(["Sources/Rill/Components/DesignSystem.swift"]),
            set(refresh.docs_capture.NATIVE),
        )
        for names in refresh.VIEWS.values():
            self.assertLessEqual(names, refresh.ALL)
        self.assertEqual(refresh.ALL, {p.name for p in (ROOT / "docs/images").glob("*.png")})

    def test_plan_is_read_only_and_includes_additional_requested_views(self):
        output = io.StringIO()
        with (
            patch.object(refresh.subprocess, "check_output", return_value=b"web/app.js\0") as git,
            patch.object(refresh, "documents", return_value={ROOT / "README.md": b"new"}) as render,
            patch.object(refresh, "refresh") as write,
            patch("sys.stdout", output),
        ):
            refresh.main(
                ["--since", "f" * 40, "--plan", "--published", "--screenshot", "graphql.png"]
            )
        git.assert_called_once()
        render.assert_called_once_with(True)
        write.assert_not_called()
        self.assertEqual(
            json.loads(output.getvalue()),
            {
                "changed_paths": ["web/app.js"],
                "documents": ["README.md"],
                "screenshots": ["graphql.png", "rill-web-narrow.png", "rill-web.png"],
            },
        )

    def test_invalid_base_never_reaches_git(self):
        with patch.object(refresh.subprocess, "check_output") as git:
            with self.assertRaises(ValueError):
                refresh.changed_paths("--output=file")
            git.assert_not_called()

    def test_default_refresh_is_offline(self):
        with (
            patch.object(refresh.docs_text, "render", return_value={}),
            patch.object(refresh.docs_release, "render") as published,
        ):
            refresh.documents(False)
        published.assert_not_called()

    def test_capture_failure_leaves_text_and_images_untouched(self):
        name = "graphql.png"

        def fail(root, names, target):
            target.mkdir()
            (target / name).write_bytes(b"partial")
            raise RuntimeError("capture failed")

        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(refresh, "ROOT", Path(tmp).resolve()),
        ):
            page = refresh.ROOT / "README.md"
            page.write_bytes(b"before")
            image = refresh.ROOT / "docs/images" / name
            image.parent.mkdir(parents=True)
            image.write_bytes(b"old")
            with (
                patch.object(refresh.docs_capture, "capture", fail),
                self.assertRaises(RuntimeError),
            ):
                refresh.refresh({page: b"after"}, {name})
            self.assertEqual(page.read_bytes(), b"before")
            self.assertEqual(image.read_bytes(), b"old")
            self.assertEqual(set(refresh.ROOT.iterdir()), {page, refresh.ROOT / "docs"})

    def test_unchanged_image_is_not_rewritten(self):
        name = "graphql.png"

        def capture(root, names, target):
            target.mkdir()
            (target / name).write_bytes(b"same")

        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(refresh, "ROOT", Path(tmp).resolve()),
        ):
            image = refresh.ROOT / "docs/images" / name
            image.parent.mkdir(parents=True)
            image.write_bytes(b"same")
            inode = image.stat().st_ino
            page = refresh.ROOT / "docs/guide/new.md"
            with patch.object(refresh.docs_capture, "capture", capture):
                self.assertEqual(refresh.refresh({page: b"new"}, {name}), ["docs/guide/new.md"])
            self.assertEqual(page.read_bytes(), b"new")
            self.assertEqual(image.stat().st_ino, inode)
