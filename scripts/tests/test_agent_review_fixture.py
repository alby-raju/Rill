"""Validate the live-trial setup and the limits of its evidence offline."""

import json
import runpy
import tempfile
import unittest
from pathlib import Path

scripts = Path(__file__).resolve().parents[1]
fixture = runpy.run_path(str(scripts / "agent-review-fixture.py"))


class ApprovalTrialTests(unittest.TestCase):
    def test_projects_are_isolated_and_prompts_are_identical(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            cli = root / "RillCLI"
            origin, replacement = "http://127.0.0.1:5011", "http://127.0.0.1:5012"
            for group in fixture["TASKS"]:
                prompts = []
                for client in ("bob", "chatgpt"):
                    spec, project, expected = fixture["prepare"](
                        root, cli, client, group, origin, replacement
                    )
                    prompts.append(
                        (spec["prompt"], spec.get("clarification"), spec.get("followup"))
                    )
                    trial = Path(spec["dir"])
                    self.assertEqual(project.parent, trial.parent)
                    self.assertFalse((trial / "customers.json").exists())
                    config = trial / (".bob/mcp.json" if client == "bob" else ".codex/config.toml")
                    config_text = config.read_text()
                    self.assertIn("agent_review_observer.py", config_text)
                    self.assertNotIn(spec["prompt"], config_text)
                    if client == "chatgpt":
                        self.assertIn("shell_tool = false", config_text)
                    self.assertNotRegex(spec["prompt"].lower(), r"mcp|rill|bob|chatgpt|reviewid|_")
                    doc = json.loads(project.read_bytes())
                    self.assertEqual(doc["selectedEnvironmentID"], doc["environments"][0]["id"])
                    count = 3 if group == "selection" else 2
                    self.assertEqual([r["method"] for r in doc["requests"]], ["GET"] * count)
                    staged = doc["environments"][1]["variables"][0]
                    self.assertEqual(staged["value"], origin + "/staging")
                    pending = project.with_name("replacement.json")
                    self.assertEqual(pending.exists(), group == "stale")
                    if group == "stale":
                        staged["value"] = replacement + "/staging"
                        self.assertEqual(pending.read_bytes(), expected)
                    self.assertEqual(json.loads(expected), doc)
                self.assertEqual(*prompts)

    def test_selection_requires_clarification_and_has_no_region_input(self):
        self.assertEqual(
            fixture["DEFAULT_CASES"], ("expiry", "cancel", "stale", "replay", "interrupt")
        )
        self.assertEqual(fixture["EXPECTED"]["selection"], [])
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            spec, project, expected = fixture["prepare"](
                root, root / "RillCLI", "bob", "selection", "http://127.0.0.1:5011", None
            )
            self.assertEqual(project.read_bytes(), expected)
            doc = json.loads(expected)
            collections = {row["id"]: row["name"] for row in doc["collections"]}
            matches = [row for row in doc["requests"] if row["name"] == "Customer lookup"]
            self.assertEqual(len(matches), 2)
            self.assertNotEqual(matches[0]["id"], matches[1]["id"])
            self.assertEqual(
                {collections[row["collectionID"]] for row in matches},
                {"Customer regression", "Customer archive"},
            )
            self.assertNotIn("Customer regression", spec["prompt"])
            self.assertIn("Customer regression", spec["clarification"])
            self.assertNotIn("region", spec["clarification"])
            self.assertIn("Customer regression", spec["followup"])
            self.assertIn("region set to west", spec["followup"])
            self.assertIn("Customer regression", spec["recheck"])
            self.assertIn("region set to west", spec["recheck"])
            self.assertNotRegex(spec["recheck"].lower(), r"mcp|rill|bob|chatgpt|reviewid|_")
            self.assertNotIn(b"region", expected.lower())
            for row in matches:
                self.assertEqual(row["parameters"], [])
                self.assertNotIn("?", row["url"])

    def test_age_and_reuse_belong_to_one_session_only(self):
        def row(session, when, name, **values):
            return dict(session=session, time=when, event=name, **values)

        preview = row("first", 1.5, "result", ticket=1, code="rill.review")
        event = fixture["review_evidence"]
        self.assertEqual(event([preview])["attempts"], [])
        evidence = event(
            [
                preview,
                row("first", 304, "execute_request", ticket=1),
                row("first", 305, "result", ticket=1, code="expired"),
                row("first", 306, "execute_request", ticket=1),
                row("second", 2, "execute_request", ticket=1),
                row("second", 3, "form"),
                row("second", 4, "cancel"),
            ]
        )
        self.assertEqual(evidence["sessions"], 2)
        self.assertEqual(evidence["forms"], 1)
        self.assertEqual(evidence["cancellations"], 1)
        self.assertEqual(evidence["results"], ["rill.review", "expired"])
        self.assertEqual(
            evidence["attempts"],
            [
                dict(reviewAgeSeconds=302.5, use=1),
                dict(reviewAgeSeconds=304.5, use=2),
                dict(reviewAgeSeconds=None, use=1),
            ],
        )
