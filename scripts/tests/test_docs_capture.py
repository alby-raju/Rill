"""Exercise the screenshot pipeline without Swift, a display or a browser."""

import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
IMAGES = ROOT / "docs/images"
with patch.object(sys, "path", [str(ROOT / "scripts"), *sys.path]):
    import docs_capture


class DocsCaptureTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.target = self.root / "stage"
        self.bin = self.root / "bin"
        self.snapshots = []
        self.builds = 0

    def capture(self, names, preview):
        private = {"GIT_CONFIG_COUNT", "GH_TOKEN", "BOB_API_KEY", "NODE_OPTIONS", "RILL_WORKSPACE"}

        def run(command, cwd, env, check, timeout, **kwargs):
            self.assertEqual(cwd, self.root)
            self.assertTrue(check)
            self.assertGreater(timeout, 0)
            self.assertFalse(private.intersection(env))
            if command[0] == "swift":
                self.assertEqual(command[:4], ["swift", "build", "--configuration", "debug"])
                if command[4:] == ["--product", "Rill"]:
                    self.builds += 1
                else:
                    self.assertEqual(command[4:], ["--show-bin-path"])
            elif command[0] == "node":
                self.assertEqual(command, ["node", "scripts/verify-web.mjs"])
                self.assertEqual(env["RILL_BROWSER"], "chromium")
                for name, filename in docs_capture.WEB.items():
                    shutil.copyfile(IMAGES / name, Path(env["RILL_SHOTS"]) / filename)
            else:
                self.assertEqual(command[0], self.bin / "Rill")
                options = dict(zip(command[1::2], command[2::2]))
                self.assertEqual(options["--ui-window-preview"], "yes")
                path = options["--ui-snapshot"]
                self.assertFalse(path.exists())
                self.assertEqual(path.parent, Path(env["CFFIXED_USER_HOME"]))
                self.snapshots.append(path)
                preview(options, path)
            return subprocess.CompletedProcess(command, 0, str(self.bin) + "\n")

        with (
            patch.dict(os.environ, dict.fromkeys(private, "ignored")),
            patch("sys.stdout", new=io.StringIO()),
            patch("sys.stderr", new=io.StringIO()),
            patch.object(docs_capture.subprocess, "run", side_effect=run),
            patch.object(docs_capture.time, "sleep"),
        ):
            docs_capture.capture(self.root, iter(names), self.target)

    def test_retry_uses_fresh_output_and_builds_once_for_multiple_states(self):
        def preview(options, path):
            self.assertEqual(options["--ui-state"], "empty")
            shutil.copyfile(IMAGES / f"welcome-{options['--ui-appearance']}.png", path)
            if len(self.snapshots) == 1:
                raise subprocess.CalledProcessError(
                    1, "Rill", output="", stderr="SCStreamErrorDomain Code=-3811"
                )

        names = {"welcome-light.png", "welcome-dark.png"}
        self.capture(names, preview)
        self.assertEqual(self.builds, 1)
        self.assertEqual(len(set(self.snapshots)), 3)
        self.assertEqual(
            [p.name for p in self.snapshots],
            ["welcome-dark.png", "welcome-light.png", "welcome-dark.png"],
        )
        self.assertEqual({path.name for path in self.target.iterdir()}, names)
        for name in names:
            self.assertEqual((self.target / name).read_bytes(), (IMAGES / name).read_bytes())

    def test_failed_sheet_stream_changes_height_only_on_retry(self):
        sizes = []

        def preview(options, path):
            sizes.append((options["--ui-width"], options["--ui-height"]))
            if len(sizes) == 1:
                raise subprocess.CalledProcessError(
                    1, "Rill", output="", stderr="SCStreamErrorDomain Code=-3811"
                )
            shutil.copyfile(IMAGES / "environment-editor.png", path)

        self.capture({"environment-editor.png"}, preview)
        self.assertEqual(sizes, [("1050", "750"), ("1050", "810")])

    def test_capture_retries_are_bounded_and_do_not_mask_unrelated_errors(self):
        for message, attempts in [("SCStreamErrorDomain Code=-3811", 5), ("preview failed", 1)]:
            self.snapshots.clear()

            def fail(options, path):
                raise subprocess.CalledProcessError(1, "Rill", output="", stderr=message)

            with self.subTest(message=message), self.assertRaises(subprocess.CalledProcessError):
                self.capture(["account-sync.png"], fail)
            self.assertEqual(len(self.snapshots), attempts)
            self.assertFalse(any(self.target.iterdir()))

    def test_missing_truncated_or_wrong_size_output_discards_entire_batch(self):
        image = (IMAGES / "welcome-light.png").read_bytes()
        for invalid in (None, image[:-24], (IMAGES / "rill-web-narrow.png").read_bytes()):

            def preview(options, path):
                if options["--ui-appearance"] == "dark":
                    path.write_bytes(image)
                elif invalid:
                    path.write_bytes(invalid)

            with self.assertRaisesRegex(RuntimeError, "welcome-light.png"):
                self.capture(["welcome-dark.png", "welcome-light.png"], preview)
            self.assertFalse(any(self.target.iterdir()))

    def test_web_only_stages_requested_view_without_swift(self):
        name = "rill-web-narrow.png"
        self.capture([name], None)
        self.assertEqual(self.builds, 0)
        self.assertEqual(list(self.target.iterdir()), [self.target / name])
        self.assertEqual((self.target / name).read_bytes(), (IMAGES / name).read_bytes())

    def test_rejects_unknown_names_and_nonempty_destinations_before_building(self):
        with self.assertRaisesRegex(ValueError, "Unknown screenshot"):
            self.capture(["../welcome-dark.png"], None)
        self.target.mkdir()
        stale = self.target / "welcome-dark.png"
        stale.write_bytes(b"old")
        with self.assertRaisesRegex(ValueError, "must be empty"):
            self.capture([stale.name], None)
        self.assertEqual(stale.read_bytes(), b"old")
        self.assertEqual(self.builds, 0)
