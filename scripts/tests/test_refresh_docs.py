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
    def test_inference_modules_select_chat_settings_and_drafting_only(self):
        for module in ("RillIntelligence", "RillProviders"):
            with self.subTest(module=module):
                names = refresh.screenshots([f"Sources/{module}/Adapter.swift"])
                self.assertEqual(
                    names, refresh.CHAT | {"ai-agents.png", "ai-bob.png", "request-suggestion.png"}
                )
                self.assertLessEqual(names, set(refresh.docs_capture.NATIVE))
                self.assertFalse(names & set(refresh.docs_capture.WEB))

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


class ReleaseRefreshTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.record = self.root / "docs/preview-inputs.json"
        self.images = self.root / "docs/images"
        self.images.mkdir(parents=True)
        for name in refresh.ALL:
            (self.images / name).write_bytes(b"reviewed")
        self.view = "Sources/Rill/Tools/RunnerView.swift"
        self.cli = "Sources/RillCLI/Commands.swift"
        self.web = "web/app.js"
        names = [self.view, self.cli, self.web]
        for name in names:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"v1")

        def mocked(target):
            self.addCleanup(target.stop)
            return target.start()

        mocked(patch.object(refresh, "ROOT", self.root))
        mocked(patch("sys.stdout", new=io.StringIO()))
        self.render = mocked(patch.object(refresh, "documents", return_value={}))
        mocked(
            patch.object(refresh.subprocess, "check_output", return_value="\0".join(names).encode())
        )
        self.record.write_text(json.dumps(refresh.release_inputs()))
        self.capture = mocked(patch.object(refresh.docs_capture, "capture", side_effect=self.stage))

    @staticmethod
    def stage(root, names, target):
        target.mkdir()
        for name in names:
            (target / name).write_bytes(b"new")

    def run_refresh(self, *args):
        self.render.return_value = {}
        refresh.main(list(args))

    def test_unchanged_release_and_check_never_launch_previews(self):
        before = self.record.read_bytes()
        self.run_refresh("--prepare-release")
        self.run_refresh("--check-release")
        self.render.assert_called_with(False)
        self.capture.assert_not_called()
        self.assertEqual(before, self.record.read_bytes())

    def test_release_check_and_plan_cannot_refresh_stale_views(self):
        before = self.record.read_bytes()
        (self.root / self.view).write_bytes(b"v2")
        with self.assertRaisesRegex(SystemExit, "collection-runner.png"):
            self.run_refresh("--check-release")
        self.run_refresh("--prepare-release", "--plan")
        self.capture.assert_not_called()
        self.assertEqual(before, self.record.read_bytes())
        self.run_refresh("--prepare-release")
        self.assertEqual(self.capture.call_args.args[1], {"collection-runner.png"})
        self.assertEqual((self.images / "collection-runner.png").read_bytes(), b"new")
        self.run_refresh("--check-release")
        self.run_refresh("--prepare-release")
        self.capture.assert_called_once()

    def test_cli_only_change_and_stale_text(self):
        (self.root / self.cli).write_bytes(b"v2")
        with self.assertRaisesRegex(SystemExit, "preview-inputs.json"):
            self.run_refresh("--check-release")
        self.run_refresh("--prepare-release")
        self.render.return_value = {self.root / "docs/FEATURES.md": b"outdated"}
        with self.assertRaisesRegex(SystemExit, "FEATURES.md"):
            refresh.main(["--check-release"])
        self.capture.assert_not_called()

    def test_capture_failure_preserves_last_review(self):
        before = self.record.read_bytes()
        (self.root / self.web).write_bytes(b"v2")
        self.capture.side_effect = RuntimeError("no Chromium")
        with self.assertRaisesRegex(RuntimeError, "no Chromium"):
            self.run_refresh("--prepare-release")
        self.assertEqual(self.capture.call_args.args[1], set(refresh.docs_capture.WEB))
        self.assertEqual(self.record.read_bytes(), before)

    def test_missing_images_and_isolated_sheet(self):
        for name in ("import-review.png", "graphql.png"):
            (self.images / name).unlink()
        with self.assertRaisesRegex(SystemExit, "import-review.png"):
            self.run_refresh("--check-release")
        self.run_refresh("--prepare-release")
        self.assertEqual(
            [c.args[1] for c in self.capture.call_args_list],
            [{"import-review.png"}, {"graphql.png"}],
        )
        self.run_refresh("--check-release")
