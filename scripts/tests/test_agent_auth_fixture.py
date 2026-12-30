"""Verify the authenticated trial's service and project without listening or launching an agent."""

import io
import json
import runpy
import tempfile
import unittest
from contextlib import ExitStack, contextmanager, redirect_stderr, redirect_stdout
from email.message import Message
from pathlib import Path
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
auth = runpy.run_path(str(SCRIPTS / "agent-auth-fixture.py"))


class AgentAuthFixtureTests(unittest.TestCase):
    def setUp(self):
        self.service = auth["CustomerAPI"]()
        self.output = io.StringIO()
        stack = ExitStack()
        self.addCleanup(stack.close)
        stack.enter_context(redirect_stdout(self.output))

    def call(self, flow, step, *, cookies=None, bearer=None):
        path = "/staging/" + flow + auth["STEPS"][step]
        return self.service.respond(
            "POST" if step == "login" else "GET",
            path,
            ["Bearer " + bearer] if bearer else [],
            [cookies] if cookies else [],
            auth["LOGIN"] if step == "login" else None,
        )

    def test_exact_authenticated_traffic_and_redaction(self):
        _, _, cookie = self.call("cookie", "login")
        self.assertIn("Secure; HttpOnly; Path=/staging", cookie)
        for step in ("lookup", "orders"):
            self.assertEqual(self.call("cookie", step, cookies=cookie.split(";")[0])[0], 200)
        _, body, _ = self.call("jwt", "login")
        token = body["access_token"]
        self.assertEqual(len(token.split(".")), 3)
        for step in ("lookup", "orders"):
            self.assertEqual(self.call("jwt", step, bearer=token)[0], 200)
        self.assertIn("traffic PASS", self.service.summary())
        self.service.respond("GET", "/private-path", [token], [cookie], None)
        self.assertIn("traffic FAIL", self.service.summary())
        for private in (auth["COOKIE_PREFIX"], token, "/private-path", "sample-42"):
            self.assertNotIn(private, self.output.getvalue())

    def test_reject_missing_stale_and_mixed_credentials(self):
        for flow in auth["FLOWS"]:
            with self.subTest(flow=flow):
                _, body, cookie = self.call(flow, "login")
                session = cookie.split(";")[0] if cookie else None
                bearer = body.get("access_token")
                self.assertEqual(self.call(flow, "lookup")[0], 401)
                mixed = self.call(
                    flow, "lookup", cookies=session or "extra", bearer=bearer or "extra"
                )
                self.assertEqual(mixed[0], 401)
                self.call(flow, "login")
                self.assertEqual(self.call(flow, "lookup", cookies=session, bearer=bearer)[0], 401)
                for mode, status in (("denied", 401), ("missing", 200)):
                    self.service.mode = mode
                    self.assertEqual(self.call(flow, "login"), (status, {}, None))
                    self.assertNotIn(flow, self.service.credentials)
                self.service.mode = "success"

    def test_project_starts_in_development_with_two_isolated_collections(self):
        project = auth["workspace"]("https://localhost:12345", "sample-anchor")
        self.assertEqual(project["selectedEnvironmentID"], project["environments"][0]["id"])
        self.assertEqual(project["environments"][0]["name"], "Development")
        self.assertEqual(project["environments"][1]["name"], "Staging")
        self.assertEqual(
            [row["name"] for row in project["collections"]], list(auth["FLOWS"].values())
        )
        self.assertEqual(len({row["id"] for row in project["requests"]}), 6)
        for row in project["requests"]:
            self.assertEqual(row["tlsProfileID"], project["tlsProfiles"][0]["id"])
            self.assertEqual(row["credential"], "")
        self.assertEqual(project["requests"][3]["extractions"][0]["selector"], "$.access_token")
        self.assertEqual(project["requests"][4]["headers"][0]["value"], "Bearer {{token}}")
        for hint in ("rill", "mcp", "preview_", "run_collection", "http 200"):
            self.assertNotIn(hint, auth["TASK"].lower())

    def test_failed_login_trials_only_pass_when_both_stop_before_lookup(self):
        for mode in ("denied", "missing"):
            with self.subTest(mode=mode):
                self.service.mode = mode
                self.service.counts.clear()
                self.assertIn("INCOMPLETE", self.service.summary())
                for flow in auth["FLOWS"]:
                    self.call(flow, "login")
                self.assertIn("traffic PASS", self.service.summary())
                self.call("cookie", "lookup")
                self.assertIn("traffic FAIL", self.service.summary())

    def test_diagnostics_compare_the_same_login_with_and_without_a_profile(self):
        project = auth["workspace"]("https://localhost:12345", "sample-anchor")
        auth["configure_diagnostics"](project)
        for environment in project["environments"]:
            self.assertEqual([row["name"] for row in environment["variables"]], ["base_url"])
        public, _, _, inherited, lookup, orders, status = project["requests"]
        self.assertEqual(public["url"], inherited["url"])
        self.assertEqual(public["body"], inherited["body"])
        self.assertNotIn("authProfileID", public)
        self.assertTrue(inherited["inheritsCollectionAuth"])
        (profile,) = project["authProfiles"]
        self.assertEqual(project["collections"][1]["authProfileID"], profile["id"])
        self.assertEqual(inherited["authProfileID"], profile["id"])
        self.assertEqual(profile["kind"], "Bearer token")
        self.assertFalse(project.get("namedSecrets"))
        for row in [lookup, orders]:
            self.assertFalse(row["inheritsCollectionAuth"])
            self.assertEqual(row["headers"][0]["value"], "Bearer {{token}}")
        self.assertNotIn("collectionID", status)
        self.assertEqual(status["url"], "{{base_url}}/status")
        marker = auth["DIAGNOSTIC_ENV"]["RILL_SECRET_" + profile["secretName"]]
        self.assertNotIn(marker, json.dumps(project))
        self.assertTrue(all(row["credential"] == "" for row in project["requests"]))

    def test_diagnostics_count_receipt_without_writing_a_reply_and_detect_retries(self):
        self.service.mode = "diagnostics"
        marker = auth["DIAGNOSTIC_ENV"]["RILL_SECRET_FIXTURE_LOGIN"]
        for header in [[], ["Bearer " + marker]]:
            result = self.service.respond("POST", "/staging/login", header, [], auth["LOGIN"])
            self.assertEqual(result, (401, {}, None))
        self.assertNotIn("traffic PASS", self.service.summary())
        handler = auth["handler"](self.service)
        request = handler.__new__(handler)
        request.command, request.path = "GET", "/staging/status"
        request.headers, request.wfile = Message(), io.BytesIO()
        request.close_connection = False
        request.do_GET()
        self.assertTrue(request.close_connection)
        self.assertEqual(request.wfile.getvalue(), b"")
        self.assertIn("traffic PASS", self.service.summary())
        request.do_GET()
        self.assertIn("traffic FAIL", self.service.summary())
        self.assertNotIn(marker, self.output.getvalue())

    def test_diagnostics_reject_wrong_or_misplaced_profile_values(self):
        self.service.mode = "diagnostics"
        marker = auth["DIAGNOSTIC_ENV"]["RILL_SECRET_FIXTURE_LOGIN"]
        for method, path, header, body in [
            ("POST", "/staging/login", ["Bearer wrong"], auth["LOGIN"]),
            ("GET", "/staging/status", ["Bearer " + marker], None),
            ("POST", "/dev/login", [], auth["LOGIN"]),
            ("GET", "/staging/jwt/customers/42", [], None),
        ]:
            self.assertEqual(self.service.respond(method, path, header, [], body)[0], 400)
        self.assertNotIn(marker, self.output.getvalue())

    def test_diagnostics_use_matching_prompts_and_scoped_profiles(self):
        origin = "https://localhost:12345"

        @contextmanager
        def disposable():
            yield self.service, origin, auth["workspace"](origin, "sample-anchor")

        def interrupt():
            lines = self.output.getvalue().splitlines()
            trial = Path(lines[1])
            self.assertEqual(lines[3], auth["DIAGNOSTIC_TASK"])
            self.assertEqual(self.service.mode, "diagnostics")
            self.assertFalse((trial / "customers.json").exists())
            config = trial / (".bob/mcp.json" if flag == "--bob" else ".codex/config.toml")
            text = config.read_text()
            self.assertNotIn(lines[3], text)
            if flag == "--bob":
                entry = json.loads(text)["mcpServers"]["rill"]
                self.assertEqual(entry["env"], auth["DIAGNOSTIC_ENV"])
            else:
                self.assertIn("[features]\nshell_tool = false", text)
                self.assertIn("[mcp_servers.rill.env]", text)
                for name, value in auth["DIAGNOSTIC_ENV"].items():
                    self.assertIn(f"{name} = {json.dumps(value)}", text)
            raise KeyboardInterrupt

        with tempfile.TemporaryDirectory() as directory:
            cli = Path(directory).resolve() / "Example CLI"
            cli.touch(mode=0o700)
            for flag in ["--bob", "--chatgpt"]:
                self.output.seek(0)
                self.output.truncate()
                with (
                    patch.dict(auth["main"].__globals__, fixture=disposable),
                    patch("threading.Event.wait", side_effect=interrupt),
                ):
                    auth["main"]([flag, str(cli), "--diagnostics"])
                self.assertIn("Project unchanged", self.output.getvalue())

    def test_parameterized_mode_only_changes_protected_routes(self):
        project = auth["workspace"]("https://localhost:12345", "sample-anchor")
        for request in project["requests"]:
            self.assertNotIn("pathParameters", request)
        auth["parameterize"](project)
        ids = set()
        for request in project["requests"]:
            if request["method"] == "POST":
                self.assertTrue(request["url"].endswith("/login"))
                self.assertNotIn("pathParameters", request)
                continue
            self.assertIn("/customers/:customerId", request["url"])
            (field,) = request["pathParameters"]
            self.assertEqual(
                (field["name"], field["value"], field["enabled"]), ("customerId", "42", True)
            )
            ids.add(field["id"])
        self.assertEqual(len(ids), 4)

    def test_missing_customer_preserves_prompt_and_requires_all_four_bindings(self):
        origin = "https://localhost:12345"

        @contextmanager
        def disposable():
            yield self.service, origin, auth["workspace"](origin, "sample-anchor")

        def interrupt():
            task, path, *_ = self.output.getvalue().splitlines()
            self.assertEqual(task, auth["TASK"])
            project = json.loads(Path(path.removeprefix("Project ")).read_text())
            fields = []
            for request in project["requests"]:
                if request["method"] == "POST":
                    self.assertNotIn("pathParameters", request)
                    continue
                self.assertIn("/customers/:customerId", request["url"])
                (field,) = request["pathParameters"]
                self.assertTrue(field["enabled"])
                self.assertEqual((field["name"], field["value"]), ("customerId", ""))
                fields.append(field["id"])
            self.assertEqual(len(set(fields)), 4)
            self.assertEqual(self.service.mode, "success")
            self.assertFalse(self.service.counts)
            raise KeyboardInterrupt

        with (
            patch.dict(auth["main"].__globals__, fixture=disposable),
            patch("threading.Event.wait", side_effect=interrupt),
        ):
            auth["main"](["--missing-customer"])
        self.assertIn("Project unchanged", self.output.getvalue())

    def test_customer_modes_are_mutually_exclusive(self):
        with redirect_stderr(self.output), self.assertRaises(SystemExit) as error:
            auth["main"](["--parameterized", "--missing-customer"])
        self.assertEqual(error.exception.code, 2)

    def test_bob_config_is_the_only_trial_file_and_all_materials_are_disposable(self):
        folders = []
        origin = "https://localhost:12345"

        @contextmanager
        def disposable():
            yield self.service, origin, auth["workspace"](origin, "sample-anchor")

        def interrupt():
            trial = Path(self.output.getvalue().splitlines()[1])
            folders.append(trial)
            files = [
                path.relative_to(trial).as_posix() for path in trial.rglob("*") if path.is_file()
            ]
            self.assertEqual(files, [".bob/mcp.json"])
            settings = json.loads((trial / files[0]).read_text())
            self.assertEqual(
                settings["mcpServers"]["rill"]["args"],
                ["mcp", "--project", str(trial.parent / "customers.json"), "--native-approval"],
            )
            raise KeyboardInterrupt

        with tempfile.TemporaryDirectory() as directory:
            cli = Path(directory).resolve() / "Example CLI"
            cli.touch(mode=0o700)
            with (
                patch.dict(auth["main"].__globals__, fixture=disposable),
                patch("threading.Event.wait", side_effect=interrupt),
            ):
                auth["main"](["--bob", str(cli), "--native-approval"])
        self.assertFalse(folders[0].parent.exists())
        self.assertIn("Project unchanged", self.output.getvalue())
