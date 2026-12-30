"""Check the agent trial prompts, expected traffic and saved state without opening a listener."""

import runpy
import unittest
from http.client import HTTPMessage
from pathlib import Path
from uuid import uuid4

fixture = runpy.run_path(str(Path(__file__).resolve().parents[1] / "agent-authoring-fixture.py"))
ORIGIN = "http://127.0.0.1:42341"
PATH = "/customers?region=west"
BODY = b'{"name":"Ada"}'


class AgentAuthoringFixtureTests(unittest.TestCase):
    def test_draft_starts_empty_and_mock_requires_redirecting_the_original_requests(self):
        draft = fixture["workspace"]("draft", ORIGIN)
        mock = fixture["workspace"]("mock", ORIGIN)
        for project in (draft, mock):
            self.assertEqual([c["name"] for c in project["collections"]], ["Customer regression"])
            self.assertFalse(project["environments"])
            self.assertIsNone(project.get("selectedEnvironmentID"))
            self.assertFalse(project.get("mockProjects"))
        self.assertEqual(draft["requests"], [])
        self.assertEqual(
            [row["url"] for row in mock["requests"]], [ORIGIN + "/customers/42", ORIGIN + "/orders"]
        )
        for row in mock["requests"]:
            self.assertEqual(row["collectionID"], mock["collections"][0]["id"])
            self.assertEqual((row["method"], row["expectedStatus"]), ("GET", "200"))
            self.assertEqual(row["auth"], "None")
            self.assertFalse(row["credential"])

    def test_prompts_supply_business_inputs_without_coaching_the_client(self):
        draft = fixture["task"]("draft", ORIGIN, 42342)
        mock = fixture["task"]("mock", ORIGIN, 42342)
        for prompt in (draft, mock):
            self.assertIn("customer regression", prompt.lower())
            for hint in ("rill", "mcp", "chatgpt", "bob", "reviewid", "mockid", "draftid"):
                self.assertNotIn(hint, prompt.lower())
            self.assertNotRegex(prompt.lower(), r"\b[a-z]+_[a-z_]+\b")
        for field in (
            ORIGIN,
            "/customers",
            "region",
            "west",
            "X-Trial",
            "blue",
            "Ada",
            "201",
            "created",
        ):
            self.assertIn(field, draft)
        for field in ("42342", "/customers/42", "/orders", "/health", "200", "202"):
            self.assertIn(field, mock)

    @staticmethod
    def headers():
        headers = HTTPMessage()
        headers["Content-Type"] = "application/json"
        headers["X-Trial"] = "blue"
        return headers

    def test_post_matches_json_semantics_and_rejects_unexpected_or_malformed_content(self):
        matches = fixture["matches_post"]
        self.assertTrue(matches(PATH, self.headers(), BODY))
        self.assertTrue(matches(PATH, self.headers(), b' { "name" : "Ada" }\n'))
        for body in (
            b"",
            b"\xff",
            b"{",
            b"[]",
            b'{"name":"Eve"}',
            b'{"name":"Ada","id":42}',
            b'{"name":"Eve","name":"Ada"}',
        ):
            with self.subTest(body=body):
                self.assertFalse(matches(PATH, self.headers(), body))

    def test_post_rejects_wrong_destinations_headers_and_credentials(self):
        matches = fixture["matches_post"]
        for path in (
            "/other?region=west",
            "/customers",
            "/customers?region=east",
            "/customers?Region=west",
            PATH + "&q=1",
        ):
            with self.subTest(path=path):
                self.assertFalse(matches(path, self.headers(), BODY))
        for name, value in (
            ("X-Trial", "red"),
            ("X-Trial", None),
            ("Content-Type", "text/plain"),
            ("Authorization", "Bearer sample"),
            ("Cookie", "sample=1"),
        ):
            with self.subTest(header=name, value=value):
                headers = self.headers()
                del headers[name]
                if value is not None:
                    headers[name] = value
                self.assertFalse(matches(PATH, headers, BODY))
        headers = self.headers()
        headers["X-Trial"] = "blue"
        self.assertFalse(matches(PATH, headers, BODY))

    def test_saved_draft_requires_exactly_one_request_and_both_assertions(self):
        original = fixture["workspace"]("draft", ORIGIN)
        query = dict(name="region", value="west", enabled=True)
        header = dict(name="X-Trial", value="blue", enabled=True)
        request = dict(
            id=str(uuid4()),
            name="Create customer",
            collectionID=original["collections"][0]["id"],
            method="POST",
            url=ORIGIN + "/customers",
            contentType="application/json",
            bodyMode="Raw text",
            body=BODY.decode(),
            parameters=[query],
            headers=[header],
            auth="None",
            expectedStatus="201",
            bodyContains="created",
        )
        saved = dict(original, requests=[request], storageRevision=str(uuid4()))

        def matches(doc):
            return fixture["saved_draft"](doc, original, ORIGIN)

        self.assertTrue(matches(saved))
        self.assertFalse(matches(original))
        self.assertFalse(matches(dict(saved, requests=[request, request])))
        self.assertFalse(matches(dict(saved, storageRevision=None)))
        for changes in (
            dict(collectionID=str(uuid4())),
            dict(method="GET"),
            dict(url=ORIGIN + "/orders"),
            dict(parameters=[dict(query, enabled=False)]),
            dict(parameters=[dict(query, name="Region")]),
            dict(headers=[dict(header, value="red")]),
            dict(body='{"name":"Bob"}'),
            dict(body='{"name":"Bob","name":"Ada"}'),
            dict(body="{"),
            dict(expectedStatus=""),
            dict(bodyContains=""),
            dict(auth="Basic"),
        ):
            with self.subTest(changes=changes):
                self.assertFalse(matches(dict(saved, requests=[dict(request, **changes)])))

    def test_mock_progress_distinguishes_route_edits_from_completed_reconfiguration(self):
        def route(path, status):
            return dict(method="GET", path=path, status=status, body="{}")

        port = 42342
        lookup = route("/customers/42", 200)
        orders = route("/orders", 202)
        health = route("/health", 200)
        mock = dict(name="Customer sandbox", port=port, routes=[lookup, orders, health])

        def stage(*projects):
            return fixture["mock_stage"]({"mockProjects": list(projects)}, port)

        self.assertEqual(stage(), "none")
        self.assertEqual(stage(mock), "initial")
        self.assertEqual(stage(mock, mock), "unexpected")
        self.assertEqual(stage(dict(mock, port=port + 1)), "unexpected")
        fixed = dict(mock, name="Customer fixed")
        success = route("/orders", 200)
        for routes in ([success, lookup, health], [orders, lookup], [lookup, success]):
            with self.subTest(routes=routes):
                self.assertEqual(stage(dict(fixed, routes=routes)), "editing")
        self.assertEqual(stage(dict(fixed, routes=[success, lookup])), "reconfigured")
        for body in ("", "{", "[]", '{"id":42}'):
            with self.subTest(body=body):
                wrong = dict(lookup, body=body)
                self.assertEqual(stage(dict(mock, routes=[wrong, orders, health])), "unexpected")
                self.assertEqual(stage(dict(fixed, routes=[success, wrong])), "unexpected")
