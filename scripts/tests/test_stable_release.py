"""Dry-run the stable packaging protocol without signing, mounting images or calling GitHub."""

import importlib.util
import io
import json
import os
import plistlib
import re
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch


def load(name):
    path = Path(__file__).resolve().parents[1] / (name + ".py")
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


release = load("stable-release")
validator = load("validate-release")
SOURCE = (release.ROOT / "Sources/RillCore/Support/RillVersion.swift").read_text()
TAG = "v" + re.search(r'let number = "([0-9.]+)"', SOURCE).group(1)
SHA = "a" * 40


class StableReleaseTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.args = SimpleNamespace(
            tag=TAG, commit=SHA, team="TEST123456", assets=Path(scratch.name)
        )
        self.plan = release.plan(TAG)

    def test_offline_plan_matches_updater_and_requires_separate_opt_in(self):
        with (
            patch.object(release, "run") as run,
            patch.object(release, "output") as output,
            patch("sys.stdout", new=io.StringIO()) as stream,
            patch("sys.argv", ["stable-release", "plan", TAG]),
        ):
            release.main()
            self.assertEqual(json.loads(stream.getvalue()), self.plan)
            run.assert_not_called()
            output.assert_not_called()
        for arch in ("arm64", "x86_64"):
            self.assertEqual(self.plan["images"][arch], f"Rill-{TAG[1:]}-{arch}.dmg")
        for tag in (TAG + "-dev.1", TAG[1:], "v999999.0.0", TAG + "/../"):
            with self.assertRaises(ValueError):
                release.plan(tag)
        for verb in ("build", "draft"):
            argv = ["stable-release", verb, TAG, "--commit", SHA, "--team", self.args.team]
            if verb == "draft":
                argv.extend(["--notes-file", "notes.md", "--assets", "assets"])
            with (
                patch("sys.argv", argv),
                patch("sys.stderr", new=io.StringIO()),
                self.assertRaises(SystemExit),
            ):
                release.main()

    def test_requires_clean_local_main_and_matching_revision(self):
        for facts in (["other"], ["main", "b" * 40], ["main", SHA, " M Package.resolved"]):
            with (
                patch("platform.system", return_value="Darwin"),
                patch.object(release, "output", side_effect=facts),
                patch.object(release, "run") as remote,
                self.assertRaises(ValueError),
            ):
                release.gate(self.args)
            remote.assert_not_called()

    def test_remote_main_immutability_tag_draft_and_check_gates(self):
        valid = [{"sha": SHA}, {"enabled": True}]
        checks = {
            "check_runs": [
                {"name": name, "conclusion": "success", "app": {"slug": "github-actions"}}
                for name in (
                    "PR validation",
                    "Release compatibility",
                    "Dependency vulnerability scan",
                    "CodeQL / swift",
                    "CodeQL / python",
                )
            ]
        }
        env = dict(
            GITHUB_REF="refs/heads/main", GITHUB_SHA=SHA, GITHUB_REPOSITORY=release.REPOSITORY
        )
        with patch.dict(os.environ, env), patch("sys.argv", ["validate-release", TAG, "--stable"]):
            with (
                patch.object(validator, "api", side_effect=[*valid, [], [], checks]),
                patch("sys.stdout", new=io.StringIO()),
            ):
                validator.main()
            for replies in (
                [{"sha": "b" * 40}],
                [{"sha": SHA}, {"enabled": False}],
                [*valid, [{"ref": "refs/tags/" + TAG}]],
                [*valid, [], [{"tag_name": "other"}] * 100, [{"tag_name": TAG}]],
                [*valid, [], [], {"check_runs": checks["check_runs"][:-1]}],
                [
                    *valid,
                    [],
                    [],
                    {
                        "check_runs": [
                            run
                            for run in checks["check_runs"]
                            if run["name"] != "Release compatibility"
                        ]
                    },
                ],
            ):
                with (
                    patch.object(validator, "api", side_effect=replies),
                    self.assertRaises(ValueError),
                ):
                    validator.main()

    def test_mounted_bundle_requires_correct_signed_commit_tag_architecture_and_notarization(self):
        app = self.args.assets / "Rill.app"
        contents = app / "Contents"
        for binary in ("MacOS/Rill", "Helpers/rill", "Resources/protoc"):
            target = contents / binary
            target.parent.mkdir(parents=True)
            target.touch()
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
            (contents / "Resources" / name).write_bytes((release.ROOT / name).read_bytes())
        info = {
            "CFBundleIdentifier": "app.rill.workbench",
            "CFBundleExecutable": "Rill",
            "CFBundleShortVersionString": TAG[1:],
            "CFBundleVersion": self.plan["build"],
            "RillReleaseTag": TAG,
            "RillSourceRevision": SHA,
        }
        plist = contents / "Info.plist"
        plist.write_bytes(plistlib.dumps(info))
        with (
            patch.object(release, "run") as run,
            patch.object(release, "output", return_value="arm64"),
        ):
            release.verify_app(app, self.args, "arm64")
            calls = str(run.call_args_list)
            for flag in (
                "--deep",
                "--check-notarization",
                self.args.team,
                "app.rill.workbench",
                "stapler",
                "--assess",
            ):
                self.assertIn(flag, calls)
            with self.assertRaises(ValueError):
                release.verify_app(app, self.args, "x86_64")
            for key in info:
                plist.write_bytes(plistlib.dumps({**info, key: "wrong"}))
                with self.assertRaises(ValueError):
                    release.verify_app(app, self.args, "arm64")

    def test_mount_is_read_only_and_always_detached_on_failure(self):
        image = self.args.assets / "candidate.dmg"
        image.write_bytes(b"synthetic")
        with (
            patch.object(release, "run") as run,
            patch.object(release, "verify_app", side_effect=ValueError),
            self.assertRaises(ValueError),
        ):
            release.inspect_image(image, self.args, "arm64")
        self.assertIn("-readonly", str(run.call_args_list))
        self.assertEqual(run.call_args.args[1], "detach")

    def test_requires_matching_team_and_sidecars_for_both_architectures(self):
        with patch.object(release, "inspect_image"):
            for arch, name in self.plan["images"].items():
                image = self.args.assets / name
                image.write_bytes(arch.encode())
                for sidecar, data in release.records(image, self.args, arch).items():
                    sidecar.write_text(data)
            files = release.assets(self.args, self.plan["images"])
            self.assertEqual(len(files), 9)
            with patch.object(self.args, "team", "WRONG12345"), self.assertRaises(ValueError):
                release.assets(self.args, self.plan["images"])
            image.write_bytes(b"modified")
            with self.assertRaises(ValueError):
                release.assets(self.args, self.plan["images"])

    def test_build_binds_revision_before_signing_and_stages_after_verification(self):
        root = self.args.assets
        (root / "dist").mkdir()
        for name in release.SUPPORT:
            (root / name).write_text("synthetic")
        images = self.plan["images"]
        calls = []

        def simulate(*cmd, **kwargs):
            if cmd[1] == "scripts/package.sh":
                self.assertEqual(kwargs["env"]["RILL_RELEASE_TAG"], TAG)
                calls.append("package")
            if cmd[0] == "/usr/bin/plutil":
                self.assertEqual(cmd[2:5], ("RillSourceRevision", "-string", SHA))
                calls.append("stamp")
            if cmd[1] == "scripts/sign-and-notarize.sh":
                self.assertEqual(cmd[2:], ("stable", "--team", self.args.team))
                calls.append("sign")
                (root / "dist" / images[arch]).write_bytes(b"synthetic")

        for arch in images:
            calls.clear()
            target = root / "dist/stable" / TAG / images[arch]
            with (
                patch.object(release, "ROOT", root),
                patch("platform.machine", return_value=arch),
                patch.dict(os.environ, RILL_SIGN_IDENTITY="test", RILL_NOTARY_PROFILE="test"),
                patch.object(release, "run", side_effect=simulate),
                patch.object(release, "gate", side_effect=lambda *_: calls.append("gate")),
                patch.object(
                    release, "inspect_image", side_effect=lambda *_: calls.append("inspect")
                ),
                patch("sys.stdout", new=io.StringIO()),
            ):
                release.build(self.args, images)
                self.assertEqual(calls, ["gate", "package", "stamp", "gate", "sign", "inspect"])
                for path, data in release.records(target, self.args, arch).items():
                    self.assertEqual(path.read_text(), data)
                with self.assertRaises(ValueError):
                    release.build(self.args, images)

    def test_creates_only_unpublished_draft_at_exact_sha_and_checks_every_digest(self):
        image = self.args.assets / "test.dmg"
        image.write_bytes(b"synthetic")
        self.args.notes_file = self.args.assets / "reviewed.md"
        self.args.notes_file.write_text("Synthetic test.")
        draft = {"tag_name": TAG, "target_commitish": SHA, "draft": True, "prerelease": False}

        def create(*command):
            self.assertEqual(command[:4], ("gh", "release", "create", TAG))
            self.assertEqual(command[command.index("--target") + 1], SHA)
            self.assertIn("--draft", command)
            self.assertNotIn("--prerelease", command)
            manifest = command[-1]
            self.assertEqual(manifest.read_text(), f"{release.digest(image)}  test.dmg\n")
            draft["assets"] = [
                {"name": path.name, "digest": "sha256:" + release.digest(path), "state": "uploaded"}
                for path in (image, manifest)
            ]

        with (
            patch.object(release, "gate") as gate,
            patch.object(release, "assets", return_value=[image]),
            patch.object(release, "run", side_effect=create),
            patch.object(release, "output", side_effect=lambda *_: json.dumps([draft])),
            patch("sys.stdout", new=io.StringIO()),
        ):
            release.draft(self.args, self.plan["images"])
            self.assertEqual(gate.call_count, 2)
        checksums = {entry["name"]: entry["digest"][7:] for entry in draft["assets"]}
        for key in ("target_commitish", "tag_name", "draft", "prerelease"):
            with self.assertRaises(ValueError):
                release.check_draft({**draft, key: None}, self.args, checksums)
        draft["assets"][0]["digest"] = None
        with self.assertRaises(ValueError):
            release.check_draft(draft, self.args, checksums)
