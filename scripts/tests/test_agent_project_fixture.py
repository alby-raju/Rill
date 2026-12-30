"""Exercise disposable agent acceptance without launching a client or opening a port."""

import importlib.util
import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("agent_fixture", SCRIPTS / "agent-project-fixture.py")
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)


class AgentProjectFixtureTests(unittest.TestCase):
    def test_bob_trial_splits_settings_from_project_and_cleans_up(self):
        self.check_trial("--bob", "Bob", ".bob/mcp.json")

    def test_chatgpt_trial_splits_settings_from_project_and_cleans_up(self):
        self.check_trial("--chatgpt", "ChatGPT desktop", ".codex/config.toml")

    def check_trial(self, flag, client, config_name):
        with tempfile.TemporaryDirectory() as directory:
            cli = Path(directory).resolve() / 'Rill "CLI" \\ 🎨\x7f'
            cli.touch(mode=0o700)
            for native in (False, True):
                with (
                    self.subTest(native=native),
                    patch.object(fixture, "ThreadingHTTPServer") as listener,
                ):
                    output = io.StringIO()
                    server = listener.return_value.__enter__.return_value
                    server.server_port = 12345
                    trial = []

                    def interrupt():
                        lines = output.getvalue().splitlines()
                        folder = Path(lines[1])
                        trial.append(folder)
                        self.assertIn(fixture.TASK, lines)
                        for hint in ("rill", "mcp", "preview_", "run_collection", "202"):
                            self.assertNotIn(hint, fixture.TASK.lower())
                        self.assertNotIn("expected 200", output.getvalue())
                        self.assertEqual(
                            sorted(p.relative_to(folder).as_posix() for p in folder.rglob("*")),
                            [Path(config_name).parent.name, config_name],
                        )
                        config = (folder / config_name).read_text(encoding="utf-8")
                        project = folder.parent / "customers.json"
                        args = ["mcp", "--project", str(project)]
                        if native:
                            args.append("--native-approval")
                        entry = {"command": str(cli), "args": args}
                        if flag == "--bob":
                            self.assertEqual(json.loads(config), {"mcpServers": {"rill": entry}})
                        else:
                            header, command, arguments = config.splitlines()
                            self.assertEqual(header, "[mcp_servers.rill]")
                            self.assertIn("🎨", command)
                            self.assertNotIn("\x7f", command)
                            self.assertEqual(
                                json.loads(command.removeprefix("command = ")), str(cli)
                            )
                            self.assertEqual(json.loads(arguments.removeprefix("args = ")), args)
                            if sys.version_info >= (3, 11):
                                import tomllib

                                self.assertEqual(
                                    tomllib.loads(config), {"mcp_servers": {"rill": entry}}
                                )
                        data = json.loads(project.read_bytes())
                        dev, staging = data["environments"]
                        self.assertEqual(data["selectedEnvironmentID"], dev["id"])
                        self.assertEqual(
                            staging["variables"][0]["value"], "http://127.0.0.1:12345/staging"
                        )
                        raise KeyboardInterrupt

                    server.serve_forever.side_effect = interrupt
                    with redirect_stdout(output):
                        fixture.main([flag, str(cli)] + (["--native-approval"] if native else []))
                    self.assertEqual(listener.call_args.args[0], ("127.0.0.1", 0))
                    self.assertFalse(trial[0].parent.exists())
                    self.assertTrue(cli.is_file())
                    self.assertIn("Synthetic traffic INCOMPLETE", output.getvalue())
                    self.assertIn("Project unchanged", output.getvalue())
                    self.assertIn(f"Traffic alone cannot qualify {client}", output.getvalue())

    def test_existing_folder_and_settings_are_never_replaced(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in (".bob/mcp.json", ".codex/config.toml"):
                config = root / "trial" / name
                config.parent.mkdir(parents=True)
                config.write_text("keep")
                with self.assertRaises(FileExistsError):
                    fixture.trial_folder(
                        root,
                        Path(sys.executable),
                        root / "customers.json",
                        False,
                        chatgpt=name.endswith(".toml"),
                    )
                self.assertEqual(config.read_text(), "keep")

    def test_no_client_and_invalid_invocations(self):
        with patch.object(fixture, "ThreadingHTTPServer") as listener:
            with tempfile.TemporaryDirectory() as directory, redirect_stderr(io.StringIO()):
                invalid = Path(directory) / "cli"
                invalid.touch(mode=0o600)
                for args in (
                    ["--native-approval"],
                    ["--bob", sys.executable, "--chatgpt", sys.executable],
                    ["--chatgpt", "cli"],
                    ["--chatgpt", str(invalid)],
                    ["--bob", sys.executable, "--native"],
                    ["--bob", "cli"],
                    ["--bob", directory],
                    ["--bob", str(invalid)],
                ):
                    with self.subTest(args=args), self.assertRaises(SystemExit) as error:
                        fixture.main(args)
                    self.assertEqual(error.exception.code, 2)
            listener.assert_not_called()
            server = listener.return_value.__enter__.return_value
            server.server_port = 12345
            server.serve_forever.side_effect = KeyboardInterrupt
            with (
                patch.object(fixture, "trial_folder") as create,
                redirect_stdout(io.StringIO()) as out,
            ):
                fixture.main([])
            create.assert_not_called()
            self.assertTrue(out.getvalue().startswith("Project "))
            self.assertIn("Local origin http://127.0.0.1:12345", out.getvalue())

    def test_changed_or_replaced_project_is_detected(self):
        with tempfile.TemporaryDirectory() as directory:
            project = Path(directory) / "customers.json"
            original = b'{"version":1}'
            project.write_bytes(original)
            self.assertTrue(fixture.unchanged(project, original))
            project.write_bytes(original + b" ")
            self.assertFalse(fixture.unchanged(project, original))
            project.unlink()
            self.assertFalse(fixture.unchanged(project, original))
            other = project.with_name("other.json")
            other.write_bytes(original)
            project.symlink_to(other)
            self.assertFalse(fixture.unchanged(project, original))

    def test_exact_request_counts_peak_and_unknown_paths(self):
        with redirect_stdout(io.StringIO()) as output:
            traffic = fixture.Traffic()
            with traffic.request("GET", "/staging/orders") as status:
                self.assertEqual(status, 202)
            for _ in range(21):
                with traffic.request("GET", "/staging/customers/42") as status:
                    self.assertEqual(status, 200)
            self.assertIn("traffic PASS", traffic.summary())
            with traffic.request("GET", "/dev/private-marker"):
                pass
            self.assertIn("traffic FAIL", traffic.summary())
            self.assertNotIn("private-marker", output.getvalue())
            peak = fixture.Traffic()

            def lookup():
                return peak.request("GET", "/staging/customers/42")

            with lookup(), lookup(), lookup():
                pass
            for _ in range(18):
                with lookup():
                    pass
            with peak.request("GET", "/staging/orders"):
                pass
            self.assertEqual(peak.counts, fixture.EXPECTED)
            self.assertIn("traffic FAIL", peak.summary())

    def test_unsupported_http_method_counts_as_unexpected(self):
        class Connection:
            def makefile(self, *args):
                return io.BytesIO(b"POST /staging/orders HTTP/1.0\r\n\r\n")

            def sendall(self, data):
                pass

        traffic = fixture.Traffic()
        with redirect_stdout(io.StringIO()):
            fixture.handler(traffic)(Connection(), ("127.0.0.1", 12345), None)
        self.assertEqual(traffic.counts, {"lookup": 0, "orders": 0, "unexpected": 1})
