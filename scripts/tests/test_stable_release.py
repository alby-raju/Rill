"""Dry-run the stable packaging protocol without signing, mounting images or calling GitHub."""

import importlib.util
import io
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest
import zipfile
from contextlib import nullcontext
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch


def load(name):
    path = Path(__file__).resolve().parents[1] / (name + ".py")
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    with patch.object(sys, "path", [str(path.parent), *sys.path]):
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

    def test_clean_mac_requires_reviewed_image_and_no_build_fallback(self):
        image = self.args.assets / self.plan["images"]["arm64"]
        image.write_bytes(b"draft")
        self.args.image = image
        self.args.sha256 = "0" * 64
        products = self.args.assets / ".build"
        app = self.args.assets / "Rill.app"
        with (
            patch.object(release, "ROOT", self.args.assets),
            patch.object(release.platform, "machine", return_value="arm64"),
            patch.object(release, "output", return_value=SHA),
            patch.object(release, "mounted_app", return_value=nullcontext(app)) as mount,
            patch.object(release, "run") as run,
        ):
            with self.assertRaisesRegex(ValueError, "digest mismatch"):
                release.verify_download(self.args, self.plan["images"])
            self.args.sha256 = release.digest(image)
            products.mkdir()
            with self.assertRaises(FileExistsError):
                release.verify_download(self.args, self.plan["images"])
            mount.assert_not_called()
            products.rmdir()
            release.verify_download(self.args, self.plan["images"])
            mount.assert_called_once_with(image.resolve(), self.args)
            run.assert_called_once_with(
                sys.executable, "scripts/verify-installed-app.py", app, products
            )
            self.assertFalse(products.exists())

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
        self.assertEqual(self.plan["images"], {"arm64": f"Rill-{TAG[1:]}-arm64.dmg"})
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
                patch("platform.machine", return_value="arm64"),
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
                {
                    "id": index,
                    "name": name,
                    "head_sha": SHA,
                    "status": "completed",
                    "conclusion": "success",
                    "app": {"id": 15368, "slug": "github-actions"},
                }
                for index, name in enumerate(
                    (
                        "PR validation",
                        "Dependency vulnerability scan",
                        "Security scan / swift",
                        "Security scan / python",
                    ),
                    start=1,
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
            ):
                with (
                    patch.object(validator, "api", side_effect=replies),
                    self.assertRaises(ValueError),
                ):
                    validator.main()
            for check in checks["check_runs"]:
                others = [run for run in checks["check_runs"] if run != check]
                for invalid in (
                    [],
                    [dict(check, head_sha="b" * 40)],
                    [dict(check, app={"id": 123, "slug": "github-actions"})],
                    [dict(check, app={"id": 15368, "slug": "other"})],
                    [dict(check, id=99, status="in_progress", conclusion=None), check],
                    [dict(check, id=99, conclusion="failure"), check],
                    [dict(check, id=99, conclusion="skipped"), check],
                ):
                    with (
                        self.subTest(name=check["name"], invalid=invalid),
                        patch.object(
                            validator,
                            "api",
                            side_effect=[*valid, [], [], {"check_runs": others + invalid}],
                        ),
                        self.assertRaisesRegex(ValueError, check["name"]),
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
            patch.object(release, "output", return_value="arm64") as archs,
        ):
            release.verify_app(app, self.args)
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
            for index in range(3):
                architectures = ["arm64"] * 3
                architectures[index] = "other"
                archs.side_effect = architectures
                with self.assertRaisesRegex(ValueError, "Wrong architecture"):
                    release.verify_app(app, self.args)
            archs.side_effect = None
            for key in info:
                plist.write_bytes(plistlib.dumps({**info, key: "wrong"}))
                with self.assertRaises(ValueError):
                    release.verify_app(app, self.args)

    def test_mount_is_read_only_and_always_detached_on_failure(self):
        image = self.args.assets / "candidate.dmg"
        image.write_bytes(b"synthetic")
        with (
            patch.object(release, "run") as run,
            patch.object(release, "verify_app", side_effect=ValueError),
            self.assertRaises(ValueError),
        ):
            release.inspect_image(image, self.args)
        self.assertIn("-readonly", str(run.call_args_list))
        self.assertEqual(run.call_args.args[1], "detach")

    def test_requires_matching_team_and_sidecars(self):
        with patch.object(release, "inspect_image"):
            image = self.args.assets / self.plan["images"]["arm64"]
            image.write_bytes(b"arm64")
            for sidecar, data in release.records(image, self.args).items():
                sidecar.write_text(data)
            files = release.assets(self.args, self.plan["images"])
            self.assertEqual(len(files), 6)
            with patch.object(self.args, "team", "WRONG12345"), self.assertRaises(ValueError):
                release.assets(self.args, self.plan["images"])
            image.write_bytes(b"modified")
            with self.assertRaises(ValueError):
                release.assets(self.args, self.plan["images"])

    def test_outdated_release_documentation_stops_the_build_before_packaging(self):
        check = (sys.executable, "scripts/refresh_docs.py", "--check-release")
        with (
            patch.object(release, "ROOT", self.args.assets),
            patch.dict(os.environ, RILL_SIGN_IDENTITY="test", RILL_NOTARY_PROFILE="test"),
            patch.object(release, "gate"),
            patch.object(
                release, "run", side_effect=[None, subprocess.CalledProcessError(1, check)]
            ) as run,
            self.assertRaises(subprocess.CalledProcessError),
        ):
            release.build(self.args, self.plan["images"])
        self.assertEqual(run.call_args.args, check)
        self.assertEqual(run.call_count, 2)

    def test_build_binds_revision_before_signing_and_stages_after_verification(self):
        root = self.args.assets
        (root / "dist").mkdir()
        for name in release.SUPPORT:
            (root / name).write_text("synthetic")
        images = self.plan["images"]
        calls = []

        def simulate(*cmd, **kwargs):
            if cmd[0] == sys.executable or cmd[1] == "scripts/test.sh":
                calls.append(cmd[1:])
            if cmd[1] == "scripts/package.sh":
                self.assertEqual(kwargs["env"]["RILL_RELEASE_TAG"], TAG)
                calls.append("package")
            if cmd[0] == "/usr/bin/plutil":
                self.assertEqual(cmd[2:5], ("RillSourceRevision", "-string", SHA))
                calls.append("stamp")
            if cmd[1] == "scripts/sign-and-notarize.sh":
                self.assertEqual(cmd[2:], ("stable", "--team", self.args.team))
                calls.append("sign")
                (root / "dist" / images["arm64"]).write_bytes(b"synthetic")

        target = root / "dist/stable" / TAG / images["arm64"]
        with (
            patch.object(release, "ROOT", root),
            patch.dict(os.environ, RILL_SIGN_IDENTITY="test", RILL_NOTARY_PROFILE="test"),
            patch.object(release, "run", side_effect=simulate),
            patch.object(release, "gate", side_effect=lambda *_: calls.append("gate")),
            patch.object(release, "inspect_image", side_effect=lambda *_: calls.append("inspect")),
            patch("sys.stdout", new=io.StringIO()),
        ):
            release.build(self.args, images)
            self.assertEqual(
                calls,
                [
                    "gate",
                    ("scripts/check-docs.py",),
                    ("scripts/refresh_docs.py", "--check-release"),
                    ("scripts/security-audit.py",),
                    ("scripts/test.sh",),
                    ("scripts/collect-dependency-notices.py", "--check"),
                    "package",
                    "stamp",
                    "gate",
                    "sign",
                    "inspect",
                ],
            )
            for path, data in release.records(target, self.args).items():
                self.assertEqual(path.read_text(), data)
            with self.assertRaises(ValueError):
                release.build(self.args, images)

    def test_release_gate_requires_apple_silicon_before_git_or_remote_checks(self):
        with (
            patch("platform.system", return_value="Darwin"),
            patch("platform.machine", return_value="other"),
            patch.object(release, "output") as output,
            patch.object(release, "run") as run,
            self.assertRaisesRegex(ValueError, "Apple silicon"),
        ):
            release.gate(self.args)
        output.assert_not_called()
        run.assert_not_called()

    def test_standalone_cli_uses_the_verified_apple_silicon_image(self):
        layout = load("cli_layout")
        images = self.plan["images"]
        root = self.args.assets
        image = root / images["arm64"]
        image.write_text("arm64")
        app = root / "Rill.app"
        for file in ("Helpers/rill", "Resources/protoc", "Frameworks/Test.dylib"):
            binary = app / "Contents" / file
            binary.parent.mkdir(parents=True)
            binary.write_text("arm64")
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
            (app / "Contents/Resources" / name).write_bytes((release.ROOT / name).read_bytes())
        native = app / "Contents/Helpers/rill"

        def complete(command, **kwargs):
            self.assertEqual(command[:2], [native, "completion"])
            return command[2].encode()

        def execute(binary, *args):
            self.assertEqual(binary.read_text(), "arm64")
            return TAG[1:] if args == ("--version",) else '{"passed":true}'

        def tools(*args):
            if args[:2] == ("/usr/bin/ditto", "-c"):
                folder, archive = args[-2:]
                with zipfile.ZipFile(archive, "x") as package:
                    for file in folder.rglob("*"):
                        if file.is_file():
                            package.write(file, file.relative_to(folder.parent))
            elif args[:2] == ("/usr/bin/ditto", "-x"):
                with zipfile.ZipFile(args[-2]) as package:
                    target = Path(args[-1]).resolve()
                    for member in package.infolist():
                        if not (target / member.filename).resolve().is_relative_to(target):
                            raise ValueError("Unexpected archive member")
                        package.extract(member, target)
            elif "scripts/verify-cli-team.py" in args:
                self.assertEqual(args[-1].read_text(), "arm64")
            else:
                self.assertIn(args[0], ("/usr/bin/codesign", "/usr/bin/lipo"))

        notarize = Mock(return_value="accepted-id")
        with (
            patch.dict(sys.modules, cli_layout=layout),
            patch.dict(os.environ, RILL_NOTARY_PROFILE="test"),
            patch.object(layout.subprocess, "check_output", side_effect=complete),
            patch.object(release.runpy, "run_path", return_value={"notarize": notarize}),
            patch.object(release, "mounted_app", return_value=nullcontext(app)) as mount,
            patch.object(release, "output", side_effect=execute),
            patch.object(release, "run", side_effect=tools),
        ):
            files = release.standalone_archive(self.args, images)
        mount.assert_called_once_with(image, self.args)
        notarize.assert_called_once()
        self.assertEqual(len(files), 3)
        archive = root / f"RillCLI-{TAG[1:]}-arm64.zip"
        self.assertIn(archive, files)
        record = json.loads(archive.with_suffix(".provenance.json").read_text())
        self.assertEqual(record["architecture"], "arm64")
        self.assertEqual(record["sha256"], release.digest(archive))
        self.assertEqual(record["sourceImageSHA256"], release.digest(image))
        self.assertEqual(record["notarization"], "accepted-id")
        self.assertEqual(record["sourceCommit"], SHA)
        with zipfile.ZipFile(archive) as package:
            for file in ("bin/rill", "Resources/protoc", "Frameworks/Test.dylib"):
                self.assertEqual(package.read(f"{archive.stem}/{file}"), b"arm64")
            self.assertEqual(package.read(f"{archive.stem}/completions/_rill"), b"zsh")
            for file in ("demo-cli.sh", "CLI.md", "CLI-REFERENCE.md", "CLI-COLLECTIONS.md"):
                self.assertIn(f"{archive.stem}/{file}", package.namelist())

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
