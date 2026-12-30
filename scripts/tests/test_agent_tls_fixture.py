"""Exercise the TLS trial with synthetic references and logs, without starting any services."""

import io
import json
import runpy
import signal
import sys
import tempfile
import unittest
from contextlib import ExitStack, redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(SCRIPTS), *sys.path]):
    import agent_tls_server as server

    trial = runpy.run_path(str(SCRIPTS / "agent-tls-fixture.py"))

GROUPS = {
    "connect": ("public", "partner"),
    "diagnose": ("host", "expired", "lapsed", "missing"),
    "refuse": ("decline",),
}
PORTS = {case: 43000 + i for i, case in enumerate(trial["NAMES"])}
ORIGINS = {case: f"https://localhost:{port}" for case, port in PORTS.items()}
REFS = {key: "synthetic-reference-" + key for key in ("client", "lapsed", "stale")}


class AgentTLSFixtureTests(unittest.TestCase):
    def test_terminal_disconnect_unwinds_service_before_removing_trial_files(self):
        for sig in (signal.SIGHUP, signal.SIGTERM):
            original = signal.getsignal(sig)
            cleanup = []
            with self.assertRaises(SystemExit) as stopped:
                with trial["handle_disconnect"](), tempfile.TemporaryDirectory() as folder:
                    root = Path(folder)
                    with ExitStack() as resources:
                        resources.callback(lambda: cleanup.append(("keychain", root.exists())))
                        resources.callback(lambda: cleanup.append(("server", root.exists())))
                        handler = signal.getsignal(sig)
                        self.assertIsNot(handler, original)
                        handler(sig, None)
            self.assertEqual(stopped.exception.code, 128 + sig)
            self.assertEqual(cleanup, [("server", True), ("keychain", True)])
            self.assertFalse(root.exists())
            self.assertIs(signal.getsignal(sig), original)

    def test_staging_only_and_identity_scope(self):
        keys = {"partner": "client", "lapsed": "lapsed", "missing": "stale", "decline": "client"}
        seen = set()
        for group, cases in GROUPS.items():
            for _ in range(2):
                doc = trial["workspace"](group, ORIGINS, "test-anchor", REFS)
                dev, staging = doc["environments"]
                self.assertEqual((dev["name"], staging["name"]), ("Development", "Staging"))
                self.assertEqual(doc["selectedEnvironmentID"], dev["id"])
                self.assertTrue(all(v["value"] not in ORIGINS.values() for v in dev["variables"]))
                urls = {"{{" + v["name"] + "}}/status": v["value"] for v in staging["variables"]}
                collection = doc["collections"][0]["id"] if group == "connect" else None
                self.assertEqual(len(doc["collections"]), int(group == "connect"))
                profiles = {p["id"]: p for p in doc["tlsProfiles"]}
                self.assertEqual(len(doc["requests"]), len(cases))
                self.assertEqual(len(profiles), len(cases))
                for case, row in zip(cases, doc["requests"]):
                    self.assertEqual(urls[row["url"]], ORIGINS[case])
                    self.assertEqual(row["collectionID"], collection)
                    self.assertEqual((row["method"], row["expectedStatus"]), ("GET", "200"))
                    self.assertEqual(row["bodyContains"], "ready")
                    self.assertFalse(row["credential"])
                    profile = profiles[row["tlsProfileID"]]
                    self.assertEqual(profile["mode"], "Custom trust")
                    self.assertEqual(profile["anchors"], ["test-anchor"])
                    self.assertFalse(profile["includeSystemRoots"])
                    self.assertIs(profile["requiresClientIdentity"], case in keys)
                    self.assertEqual(profile.get("identityReference"), REFS.get(keys.get(case)))
                    for identifier in (row["id"], profile["id"]):
                        self.assertNotIn(identifier, seen)
                        seen.add(identifier)

    def test_client_setup_and_prompts_do_not_disclose_answers_or_identity_references(self):
        for client in ("bob", "chatgpt"):
            with tempfile.TemporaryDirectory() as folder, redirect_stdout(io.StringIO()) as output:
                root = Path(folder)
                (root / "ca.der").write_bytes(b"synthetic-anchor")
                service = SimpleNamespace(origins=ORIGINS)
                trial["prepare"](root, root / "RillCLI", client, service, REFS)
                rows = [json.loads(line) for line in output.getvalue().splitlines()]
                self.assertEqual({row["group"]: row["prompt"] for row in rows}, trial["TASKS"])
                for row in rows:
                    prompt = row["prompt"].lower()
                    self.assertIn("staging", prompt)
                    self.assertNotRegex(
                        prompt, r"rill|mcp|bob|chatgpt|keychain|tls|certificat|expir|declin|refus|_"
                    )
                    config = ".bob/mcp.json" if client == "bob" else ".codex/config.toml"
                    text = (Path(row["dir"]) / config).read_text()
                    for ref in REFS.values():
                        self.assertNotIn(ref, output.getvalue() + text)
                    self.assertNotIn("--native-approval", text)
                    if client == "chatgpt":
                        self.assertIn("shell_tool = false", text)

    def test_apache_counts_separate_connections_requests_and_verified_peers(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            with patch.object(server, "_serial", return_value=0xABCD):
                service = server._Service(root, PORTS, SimpleNamespace(poll=lambda: None))
            for case in PORTS:
                connected = case not in ("missing", "decline")
                (root / f"{case}.errors").write_text("AH01964: accepted\n" if connected else "")
                (root / f"{case}.access").write_text("")
            (root / "public.access").write_text("1 200 NONE -\n")
            (root / "partner.access").write_text("1 200 SUCCESS 00abcd\n")
            self.assertEqual(service.counts(), {case: trial["expected"](case) for case in PORTS})
            self.assertEqual(service.expired_client_rejections(), 0)

            (root / "lapsed.errors").write_text(
                "AH01964: accepted\nAH02276: Certificate Verification: Error (10): expired\n"
                "AH01964: accepted\nAH02276: Certificate Verification: Error (20): unknown\n"
            )
            self.assertEqual(service.expired_client_rejections(), 1)
            (root / "partner.access").write_text("1 200 SUCCESS DEAD\n1 200 NONE -\n")
            (root / "decline.access").write_text("1 200 SUCCESS ABCD\n")
            (root / "public.access").write_text("- 200 NONE -\n1 403 NONE -\n")
            totals = service.counts()
            self.assertEqual(
                totals["lapsed"], dict(connections=2, requests=0, verified=0, unexpected=0)
            )
            self.assertEqual(
                totals["partner"], dict(connections=1, requests=2, verified=0, unexpected=2)
            )
            self.assertEqual(totals["decline"]["unexpected"], 1)
            self.assertEqual(totals["public"]["unexpected"], 2)
            self.assertNotIn("DEAD", json.dumps(totals))
