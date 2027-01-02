"""Check identity selection and notarization using synthetic command output only."""

import importlib.util
import json
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


def load():
    path = Path(__file__).resolve().parents[1] / "developer-id.py"
    spec = importlib.util.spec_from_file_location("developer_id", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


signing = load()
TEAM = "TEST123456"
NAME = f"Developer ID Application: Example, Inc. ({TEAM})"
SHA = "0123456789ABCDEF" * 2 + "01234567"
OTHER = "Developer ID Application: Second Example (DEMO654321)"
OTHER_SHA = "B" * 40
INSTALLER = f"Developer ID Installer: Example, Inc. ({TEAM})"


class TimestampTests(unittest.TestCase):
    def timeout(self):
        return subprocess.CalledProcessError(
            1, "codesign", stderr="Rill.app: A timestamp was expected but was not found."
        )

    def test_retry_uses_only_resolved_apple_address_and_preserves_options(self):
        addresses = [
            (None, None, None, None, (ip, 80)) for ip in ["127.0.0.1", "8.8.8.8", "17.1.2.3"]
        ]
        for image in [False, True]:
            with (
                self.subTest(image=image),
                patch.object(signing.socket, "getaddrinfo", return_value=addresses) as resolve,
                patch.object(signing, "run", side_effect=[self.timeout(), None]) as run,
            ):
                signing.sign_with_timestamp(Path("test"), SHA, image=image)
                self.assertEqual(resolve.call_args.args[0], "timestamp.apple.com")
                original, retry = (call.args for call in run.call_args_list)
                self.assertIn("--timestamp", original)
                self.assertEqual("runtime" in original, not image)
                self.assertEqual(
                    retry,
                    tuple(
                        "--timestamp=http://17.1.2.3/ts01" if arg == "--timestamp" else arg
                        for arg in original
                    ),
                )

    def test_no_timestamp_is_fatal_and_retries_are_bounded(self):
        for ips, attempts in [
            (["192.0.2.1"], 1),
            (["17.1.1.1"] * 4, 2),
            ([f"17.1.1.{i}" for i in range(1, 6)], 4),
        ]:
            with (
                self.subTest(ips=ips),
                patch.object(
                    signing.socket,
                    "getaddrinfo",
                    return_value=[(None, None, None, None, (ip, 80)) for ip in ips],
                ),
                patch.object(signing, "run", side_effect=self.timeout()) as run,
                self.assertRaisesRegex(ValueError, "did not timestamp"),
            ):
                signing.sign_with_timestamp(Path("test"), SHA)
            self.assertEqual(run.call_count, attempts)

    def test_identity_failure_is_never_retried(self):
        with (
            patch.object(signing.socket, "getaddrinfo") as resolve,
            patch.object(
                signing,
                "run",
                side_effect=subprocess.CalledProcessError(
                    1, "codesign", stderr="Identity unavailable"
                ),
            ),
            self.assertRaises(subprocess.CalledProcessError),
        ):
            signing.sign_with_timestamp(Path("test"), SHA)
        resolve.assert_not_called()


class IdentityTests(unittest.TestCase):
    def test_unsupported_host_stops_before_accessing_signing_credentials(self):
        with (
            patch("sys.argv", ["developer-id", "preview"]),
            patch("platform.system", return_value="Darwin"),
            patch("platform.machine", return_value="other"),
            patch.object(signing, "preflight") as preflight,
            patch("sys.stderr"),
            self.assertRaises(SystemExit),
        ):
            signing.main()
        preflight.assert_not_called()

    def test_auto_selection_ignores_other_certificate_types_and_revoked_entries(self):
        listing = f"""
  1) {"C" * 40} "Apple Development: Example ({TEAM})"
  2) {"D" * 40} "{INSTALLER}"
  3) {OTHER_SHA} "{OTHER}" (CSSMERR_TP_CERT_REVOKED)
  4) {SHA} "{NAME}"
     4 valid identities found
"""
        self.assertEqual(signing.select_identity(listing), (SHA, TEAM))

    def test_exact_name_or_case_insensitive_fingerprint_selects_one_identity(self):
        listing = f'  1) {SHA} "{NAME}"\n  2) {OTHER_SHA} "{OTHER}"'
        self.assertEqual(signing.select_identity(listing, team=TEAM), (SHA, TEAM))
        for requested in (NAME, SHA, SHA.lower()):
            with self.subTest(requested=requested):
                self.assertEqual(signing.select_identity(listing, requested), (SHA, TEAM))
        for requested in (None, "Example", SHA[:12], "F" * 40):
            with self.subTest(requested=requested), self.assertRaises(ValueError):
                signing.select_identity(listing, requested)
        with self.assertRaises(ValueError):
            signing.select_identity(listing, NAME, "DEMO654321")

    def test_two_certificates_for_one_team_require_a_unique_selection(self):
        listing = f'  1) {SHA} "{NAME}"\n  2) {OTHER_SHA} "{NAME}"'
        for requested in (None, NAME):
            with self.subTest(requested=requested), self.assertRaises(ValueError):
                signing.select_identity(listing, requested, TEAM)
        self.assertEqual(signing.select_identity(listing, OTHER_SHA), (OTHER_SHA, TEAM))

    def test_explicit_request_cannot_override_missing_or_invalid_certificate(self):
        for listing in (
            "     0 valid identities found",
            f'  1) {SHA} "{INSTALLER}"',
            f'  1) {SHA} "{NAME}" (CSSMERR_TP_CERT_REVOKED)',
            f'  1) {SHA} "Developer ID Application: Example (SHORT)"',
            f'  1) {SHA[:39]} "{NAME}"',
        ):
            for requested in (None, SHA):
                with (
                    self.subTest(listing=listing, requested=requested),
                    self.assertRaises(ValueError),
                ):
                    signing.select_identity(listing, requested)


class NotarizationTests(unittest.TestCase):
    image = Path("Example build/Rill.dmg")
    profile = "Synthetic profile"

    def test_waits_for_json_result_and_returns_accepted_submission_id(self):
        result = json.dumps({"status": "Accepted", "id": "a-test-id"})
        with (
            patch.object(signing, "output", return_value=result) as output,
            patch("builtins.print"),
        ):
            self.assertEqual(signing.notarize(self.image, self.profile), "a-test-id")
        output.assert_called_once()
        command = tuple(map(str, output.call_args.args))
        tool = command.index("notarytool")
        self.assertEqual(command[tool + 1 : tool + 3], ("submit", str(self.image)))
        self.assertIn("--wait", command)
        self.assertEqual(command[command.index("--keychain-profile") + 1], self.profile)
        self.assertEqual(command[command.index("--output-format") + 1], "json")

    def test_requires_explicit_acceptance_and_a_submission_id(self):
        for result in (
            {"status": "Invalid", "id": "a-test-id"},
            {"status": "In Progress", "id": "a-test-id"},
            {"status": "Accepted"},
            {"status": "Accepted", "id": ""},
            {"id": "a-test-id"},
        ):
            with (
                self.subTest(result=result),
                patch.object(signing, "output", return_value=json.dumps(result)),
                self.assertRaises(ValueError),
            ):
                signing.notarize(self.image, self.profile)


class PackageTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.dist = Path(scratch.name).resolve()
        self.app = self.dist / "Rill.app"
        self.info = self.app / "Contents/Info.plist"
        for path in ("MacOS/Rill", "Helpers/rill", "Resources/protoc", "Frameworks/Test.dylib"):
            binary = self.app / "Contents" / path
            binary.parent.mkdir(parents=True)
            binary.touch()
        self.info.write_bytes(
            plistlib.dumps(
                {"CFBundleIdentifier": "app.rill.workbench", "CFBundleShortVersionString": "1.2.3"}
            )
        )

    def test_missing_helper_stops_before_signing(self):
        (self.app / "Contents/Helpers/rill").unlink()
        with patch.object(signing, "run") as run, self.assertRaises(ValueError):
            signing.sign_app(self.app, SHA, TEAM)
        run.assert_not_called()

    def test_wrong_architecture_stops_before_signing_any_component(self):
        for name in ("MacOS/Rill", "Helpers/rill", "Resources/protoc"):
            wrong = self.app / "Contents" / name
            with (
                self.subTest(binary=name),
                patch.object(signing, "run") as run,
                patch.object(
                    signing,
                    "output",
                    side_effect=lambda *cmd: "other" if cmd[-1] == wrong else "arm64",
                ),
                self.assertRaisesRegex(ValueError, "arm64"),
            ):
                signing.sign_app(self.app, SHA, TEAM)
            run.assert_not_called()

    def test_preview_isolated_from_stable_and_verified_before_exposing_files(self):
        def simulate(*cmd, **kwargs):
            if cmd[0] == "/bin/zsh":
                self.assertNotIn("RILL_RELEASE_TAG", kwargs["env"])
            if cmd[0] == "/usr/bin/ditto" and cmd[1] == self.app:
                shutil.copytree(cmd[1], cmd[2])
            if cmd[:2] == (signing.HDIUTIL, "create"):
                cmd[-1].write_bytes(b"synthetic")

        def output(*args):
            if args[:2] == ("/usr/bin/lipo", "-archs"):
                return "arm64"
            if args[0] == "/usr/bin/shasum":
                return "0" * 64
            return SHA if args[1] == "rev-parse" else ""

        folder = self.dist / "developer-id" / SHA[:12]
        with (
            patch.dict(os.environ, RILL_RELEASE_TAG="v1.2.3"),
            patch.object(signing, "DEVELOPMENT", self.dist),
            patch.object(signing, "DIST", self.dist),
            patch.object(signing, "run", side_effect=simulate) as run,
            patch.object(signing, "output", side_effect=output),
            patch.object(signing, "notarize", side_effect=["app-id", "disk-id"]) as submit,
            patch.object(signing, "verify_preview") as verify,
            patch("builtins.print"),
        ):
            signing.sign_package("preview", SHA, TEAM, "test")
        self.assertEqual(submit.call_count, 2)
        verify.assert_called_once()
        signed = [call.args for call in run.call_args_list if "--sign" in call.args]
        self.assertEqual(
            [c[-1].name for c in signed[:-1]], ["Test.dylib", "rill", "protoc", "Rill.app"]
        )
        for cmd in signed:
            self.assertIn("--timestamp", cmd)
        for cmd in signed[:-1]:
            self.assertIn("runtime", cmd)
        self.assertNotIn("RillSourceRevision", plistlib.loads(self.info.read_bytes()))
        info = plistlib.loads((folder / "Rill.app/Contents/Info.plist").read_bytes())
        self.assertEqual(info["RillSourceRevision"], SHA)
        self.assertNotIn("RillReleaseTag", info)
        image = next(folder.glob("*-preview.dmg"))
        record = json.loads(image.with_suffix(".dmg.provenance.json").read_text())
        self.assertEqual(record["architecture"], "arm64")
        self.assertEqual(
            (record["appSubmission"], record["imageSubmission"]), ("app-id", "disk-id")
        )
        self.assertEqual(
            image.with_suffix(".dmg.sha256").read_text(), "0" * 64 + f"  {image.name}\n"
        )

    def test_stable_rejects_untagged_app_before_signing(self):
        with (
            patch.object(signing, "DIST", self.dist),
            patch.object(signing, "output", return_value=SHA),
            patch.object(signing, "run") as run,
            self.assertRaises(ValueError),
        ):
            signing.sign_package("stable", SHA, TEAM, "test")
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
