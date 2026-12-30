"""Regression coverage for fail-closed repository/release checks."""

import importlib.util
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parent.parent
RELEASE_JOBS = {
    "validation.yml": {"validation": "PR validation"},
    "security.yml": {
        "dependencies": "Dependency vulnerability scan",
        "swift": "Security scan / swift",
        "python": "Security scan / python",
    },
}


def load(name):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    with patch.object(sys, "path", [str(SCRIPTS), *sys.path]):
        spec.loader.exec_module(module)
    return module


class RepositoryChecks(unittest.TestCase):
    def test_window_launch_requires_fresh_snapshot_and_interaction_results(self):
        preview = load("preview_app")
        with tempfile.TemporaryDirectory() as temporary, patch("sys.stdout", new=io.StringIO()):
            app = Path(temporary) / "Rill.app"
            expected = ["CONTAINED", "INTERACTIONS_OK"]
            captures = []

            def launch(command, check, timeout):
                self.assertTrue(check)
                self.assertGreater(timeout, 0)
                output = command[command.index("--stdout") + 1]
                snapshot = command[command.index("--ui-snapshot") + 1]
                self.assertFalse(snapshot.exists())
                captures.append(snapshot)
                if len(captures) != 2:
                    snapshot.write_bytes(b"p" * 1200)
                output.write_text("CONTAINED" if len(captures) == 3 else " ".join(expected))

            with patch.object(preview.subprocess, "run", side_effect=launch):
                log, png = preview.capture(app, "selector-layout", [], expected)
                self.assertIn("INTERACTIONS_OK", log)
                self.assertEqual(len(png), 1200)
                for _ in range(2):
                    with self.assertRaisesRegex(RuntimeError, "Missing interaction"):
                        preview.capture(app, "selector-layout", [], expected)
            self.assertEqual(len(set(captures)), 3)

    def test_window_launch_rejects_layout_warnings_despite_success_markers(self):
        preview = load("preview_app")
        with tempfile.TemporaryDirectory() as temporary, patch("sys.stdout", new=io.StringIO()):
            app = Path(temporary) / "Rill.app"

            def launch(command, check, timeout):
                command[command.index("--stdout") + 1].write_text("RILL_COLLECTION_ROW_OK")
                command[command.index("--ui-snapshot") + 1].write_bytes(b"p" * 1200)
                command[command.index("--stderr") + 1].write_text(diagnostic)

            with patch.object(preview.subprocess, "run", side_effect=launch):
                for diagnostic in (
                    "WARNING: Application performed a reentrant operation in its NSTableView delegate.",
                    "NSHostingView is being laid out reentrantly while rendering its SwiftUI content.",
                    "Publishing changes from within view updates is not allowed.",
                ):
                    with (
                        self.subTest(diagnostic=diagnostic),
                        self.assertRaisesRegex(
                            RuntimeError, "collection-actions reported a layout warning"
                        ),
                    ):
                        preview.capture(app, "collection-actions", [], ["RILL_COLLECTION_ROW_OK"])

    def test_license_check_requires_new_terms_and_complete_historical_grant(self):
        checker = load("check-docs")
        license_text = (checker.ROOT / "LICENSE").read_bytes()
        checker.check_license(license_text)
        original = license_text.index(b"MIT License\n")
        for broken in (
            license_text[original:],
            license_text[:original],
            license_text[:-12],
            license_text.replace(b"License 1.1", b"License 1.0"),
            license_text.replace(b"915db74", b"0000000"),
            license_text.replace(b"cc7d536", b"0000000"),
            license_text.replace(b"4. Contributions and branding", b""),
        ):
            with self.assertRaises(ValueError):
                checker.check_license(broken)

    def test_docs_check_excludes_installed_dependencies_but_still_checks_first_party_links(self):
        checker = load("check-docs")
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "docs").mkdir()
            shutil.copy2(checker.ROOT / "docs/CAPABILITIES.csv", root / "docs/CAPABILITIES.csv")
            shutil.copy2(checker.ROOT / "LICENSE", root / "LICENSE")
            (root / "README.md").write_text("First-party documentation.\n")
            dependency = root / "scripts/conformance/node_modules/example"
            dependency.mkdir(parents=True)
            (dependency / "README.md").write_text(
                "[External package source](not-in-installed-package)\n"
            )
            with (
                patch.object(checker, "ROOT", root),
                patch.object(checker, "REQUIRED", ["LICENSE", "README.md"]),
                patch("sys.stdout", new=io.StringIO()),
            ):
                checker.check()
                (root / "README.md").write_text("[First-party broken link](missing.md)\n")
                with self.assertRaisesRegex(ValueError, "Broken link in README.md"):
                    checker.check()

    def test_handbook_links_follow_headings_and_both_picture_sources(self):
        checker = load("check-docs")
        with (
            tempfile.TemporaryDirectory() as temporary,
            patch.object(checker, "ROOT", Path(temporary)),
        ):
            root = checker.ROOT
            index = root / "README.md"
            guide = root / "guide.md"
            guide.write_text("## Contact & feedback\n## Contact & feedback\n")
            index.write_text(
                "# Home\n[Top](#home) [Contact](guide.md#contact--feedback-1)\n"
                '<picture><source srcset="dark.png"><img src="light.png"></picture>\n'
                "```md\n[Example](#unpublished)\n```\n"
            )
            (root / "light.png").touch()
            with self.assertRaisesRegex(ValueError, "dark.png"):
                checker.check_links([index, guide])
            (root / "dark.png").touch()
            self.assertEqual(checker.check_links([index, guide]), 4)
            guide.write_text("## Contact & feedback\n")
            with self.assertRaisesRegex(ValueError, "guide.md#contact--feedback-1"):
                checker.check_links([index, guide])

    def test_only_explicit_documentation_changes_match_docs_allowlist(self):
        plan = load("ci-plan")
        self.assertTrue(
            plan.docs_only(["README.md", "docs/FEATURES.md", "docs/images/welcome.png"])
        )
        for paths in [
            [],
            [""],
            ["Sources/Rill/App/RillApp.swift"],
            ["README.md", "Package.resolved"],
            ["docs/helper.py"],
            [".github/workflows/validation.yml"],
            ["LICENSE"],
            ["Sources/old.swift", "docs/new.md"],
        ]:
            self.assertFalse(plan.docs_only(paths))

    def test_forms_and_tested_planner_changes_skip_browser_checks(self):
        plan = load("ci-plan")
        self.assertTrue(
            plan.repository_only(
                [
                    "docs/CODE_OF_CONDUCT.md",
                    ".github/DISCUSSION_TEMPLATE/q-a.yml",
                    "scripts/ci-plan.py",
                    "scripts/tests/test_repository_checks.py",
                ]
            )
        )
        for paths in [
            [],
            [".github/workflows/security.yml"],
            ["scripts/security-scan.py"],
            ["Package.swift"],
            [".github/DISCUSSION_TEMPLATE/run.sh"],
            ["Sources/Rill/App/RillApp.swift", ".github/DISCUSSION_TEMPLATE/q-a.yml"],
        ]:
            self.assertFalse(plan.repository_only(paths))

    def test_browser_validation_for_pull_requests_and_pushes(self):
        plan = load("ci-plan")
        for event, paths, web in (
            ("pull_request", ["docs/TESTING.md"], False),
            ("pull_request", ["Sources/Rill/main.swift"], True),
            ("pull_request", ["Sources/old.swift", "docs/new.md"], True),
            ("pull_request", [".github/workflows/validation.yml"], True),
            ("pull_request", [], True),
            ("push", ["README.md"], True),
        ):
            with self.subTest(event=event, paths=paths):
                self.assertEqual(plan.browser_required(event, paths), web)
        for event in ("schedule", "workflow_dispatch", "unrecognized"):
            with self.subTest(event=event), self.assertRaises(ValueError):
                plan.browser_required(event, [])

    def test_tls_fixture_is_valid_under_strict_chain_verification(self):
        with tempfile.TemporaryDirectory() as directory:
            subprocess.run(
                [sys.executable, SCRIPTS / "tls-fixture.py", directory, "--materials-only"],
                check=True,
            )
            for role, certificates in (
                ("sslserver", ["server.pem"]),
                ("sslclient", ["client.pem", "ec-client.pem", "chained-client.pem"]),
            ):
                subprocess.run(
                    [
                        "openssl",
                        "verify",
                        "-x509_strict",
                        "-purpose",
                        role,
                        "-CAfile",
                        "ca.pem",
                        "-untrusted",
                        "intermediate.pem",
                        *certificates,
                    ],
                    cwd=directory,
                    check=True,
                    stdout=subprocess.PIPE,
                )

    def test_vulnerability_scan_rejects_matches_and_incomplete_service_results(self):
        audit = load("security-audit")
        swift_count = len(json.loads((audit.ROOT / "Package.resolved").read_text())["pins"])
        python_pins = [
            (audit.ROOT / name).read_text().strip()
            for name in ("requirements-dev.txt", "verification/grpc-requirements.txt")
        ]
        browser = json.loads((audit.ROOT / "web/package-lock.json").read_text())["packages"]
        browser_pins = {k.split("node_modules/")[-1]: v["version"] for k, v in browser.items() if k}
        self.assertIn("playwright", browser_pins)
        count = swift_count + len(python_pins) + len(browser_pins)
        for results, expected in [([{}] * count, 0), ([{"vulns": [{"id": "TEST-1"}]}] * count, 1)]:
            response = io.BytesIO(json.dumps({"results": results}).encode())
            with (
                patch.object(audit, "urlopen", return_value=response) as request,
                patch("sys.stdout", new=io.StringIO()),
            ):
                self.assertEqual(audit.main(), expected)
                queries = json.loads(request.call_args.args[0].data)["queries"]
                for name, version in browser_pins.items():
                    self.assertIn(
                        {"package": {"name": name, "ecosystem": "npm"}, "version": version},
                        queries,
                    )
                for pin in python_pins:
                    name, version = pin.split("==")
                    self.assertIn(
                        {"package": {"name": name, "ecosystem": "PyPI"}, "version": version},
                        queries,
                    )
        for results in [[], [{"error": "service failure"}] * count]:
            response = io.BytesIO(json.dumps({"results": results}).encode())
            with (
                patch.object(audit, "urlopen", return_value=response),
                self.assertRaises(ValueError),
            ):
                audit.main()

    def test_required_release_checks_match_workflow_job_names(self):
        for filename, expected in RELEASE_JOBS.items():
            workflow = (SCRIPTS.parent / ".github/workflows" / filename).read_text()
            jobs = workflow.partition("\njobs:\n")[2]
            # Match static job names at the job field indentation, excluding named steps.
            for job, name in expected.items():
                with self.subTest(workflow=filename, job=job):
                    pattern = rf"^  {job}:\n(?:    .*\n)*?    name: (.+)$"
                    self.assertEqual(re.findall(pattern, jobs, re.MULTILINE), [name])

    def test_release_requires_new_versioned_tag_main_and_successful_checks(self):
        release = load("validate-release")
        version = re.search(
            r'"(\d+\.\d+\.\d+)"',
            (SCRIPTS.parent / "Sources/RillCore/Support/RillVersion.swift").read_text(),
        ).group(1)
        tag = "v" + version + "-dev.1"
        names = [name for jobs in RELEASE_JOBS.values() for name in jobs.values()]
        sha = "a" * 40
        checks = {
            "check_runs": [
                {
                    "id": index,
                    "name": name,
                    "head_sha": sha,
                    "status": "completed",
                    "conclusion": "success",
                    "app": {"id": 15368, "slug": "github-actions"},
                }
                for index, name in enumerate(names, start=1)
            ]
        }
        env = {
            "GITHUB_REF": "refs/heads/main",
            "GITHUB_REPOSITORY": "owner/repo",
            "GITHUB_SHA": sha,
        }
        with patch.dict(os.environ, env), patch("sys.argv", ["validate-release", tag]):
            with (
                patch.object(release, "api", side_effect=[[], [], checks]) as api,
                patch("sys.stdout", new=io.StringIO()),
            ):
                release.main()
            api.assert_called_with(f"repos/owner/repo/commits/{sha}/check-runs?per_page=100")
            for expected in checks["check_runs"]:
                name = expected["name"]
                other = [run for run in checks["check_runs"] if run != expected]
                for change in (
                    None,
                    {"conclusion": "failure"},
                    {"conclusion": "cancelled"},
                    {"conclusion": "skipped"},
                    {"conclusion": "neutral"},
                    {"status": "in_progress", "conclusion": None},
                    {"head_sha": "b" * 40},
                    {"app": {"id": 123, "slug": "github-actions"}},
                    {"app": {"id": 15368, "slug": "another-app"}},
                    {"app": None},
                ):
                    runs = other if change is None else [*other, {**expected, **change}]
                    with (
                        self.subTest(check=name, change=change),
                        patch.object(release, "api", side_effect=[[], [], {"check_runs": runs}]),
                        self.assertRaisesRegex(ValueError, name),
                    ):
                        release.main()
                rerun = {**expected, "id": 100, "conclusion": "failure"}
                runs = [*checks["check_runs"], rerun]
                with (
                    self.subTest(rerun=name),
                    patch.object(release, "api", side_effect=[[], [], {"check_runs": runs}]),
                    self.assertRaisesRegex(ValueError, name),
                ):
                    release.main()
            with (
                patch.dict(os.environ, {"GITHUB_SHA": "main"}),
                patch.object(release, "api") as api,
                self.assertRaisesRegex(ValueError, "full commit SHA"),
            ):
                release.main()
            api.assert_not_called()
            for replies in [
                [[{"ref": "refs/tags/" + tag}]],
                [[], [{"tag_name": tag}]],
                [[], [], {"check_runs": []}],
            ]:
                with (
                    patch.object(release, "api", side_effect=replies),
                    self.assertRaises(ValueError),
                ):
                    release.main()
            with (
                patch.dict(os.environ, {"GITHUB_REF": "refs/heads/feature"}),
                self.assertRaises(ValueError),
            ):
                release.main()
            with (
                patch("sys.argv", ["validate-release", "v999999.0.0-dev.1"]),
                self.assertRaises(ValueError),
            ):
                release.main()


if __name__ == "__main__":
    unittest.main()
