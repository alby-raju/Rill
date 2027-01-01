"""Keep the operator trials equivalent without starting clients or opening any sockets."""

import io
import json
import runpy
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(SCRIPTS), *sys.path]):
    fixture = runpy.run_path(str(SCRIPTS / "agent-spec-fixture.py"))


class SpecTrialTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        self.cli = self.root / "RillCLI"
        self.cli.touch(mode=0o700)
        self.ca = self.root / "ca.pem"

    def test_clients_receive_equivalent_prompts_and_isolated_sources(self):
        prompts = {}
        prepare = fixture["prepare"]
        for port, (client, source) in enumerate(
            ((c, s) for c in ("bob", "chatgpt") for s in ("file", "url")), 40000
        ):
            origin = f"https://localhost:{port}"
            folder = self.root / f"{client}-{source}"
            server = SimpleNamespace(origin=origin)
            with (
                patch.dict(prepare.__globals__, serve=lambda *_: server),
                redirect_stdout(io.StringIO()),
            ):
                prepare(folder, client, source, self.cli, self.ca, None)
            project = folder / "trial"
            prompt = (folder / "prompt.txt").read_text()
            self.assertEqual(origin in prompt, source == "url")
            neutral = prompt.replace(origin, "<origin>")
            self.assertEqual(prompts.setdefault(source, neutral), neutral)
            spec = project / "orders.json"
            self.assertEqual(spec.exists(), source == "file")
            if spec.exists():
                document = json.loads(spec.read_text())
                self.assertEqual(document["servers"], [{"url": origin}])
                self.assertEqual(document["security"], [{"staff": []}])
                self.assertEqual(len(document["paths"]), 2)
            config = project / (".bob/mcp.json" if client == "bob" else ".codex/config.toml")
            self.assertIn(origin, config.read_text())
            self.assertIn("--native-approval", config.read_text())
            for path in folder.rglob("*"):
                if path.is_file():
                    self.assertNotIn(fixture["TOKEN"], path.read_text())

    def test_relay_refuses_unexpected_destination_or_extra_flags(self):
        folder = self.root / "bob-url"
        folder.mkdir()
        for origin, extra in (
            ("https://example.invalid", []),
            ("https://localhost:40000", ["--auth", "bearer"]),
        ):
            (folder / "origin").write_text(origin)
            args = [
                "observe.py",
                str(folder),
                str(self.cli),
                *fixture["api_args"](origin, self.ca),
                *extra,
            ]
            with patch.object(sys, "argv", args), patch.object(fixture["audit"], "run") as launch:
                with self.assertRaises(SystemExit):
                    fixture["observe"]()
                launch.assert_not_called()
