"""Exercise the review observer with synthetic frames and no child processes."""

import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

with patch.object(sys, "path", [str(Path(__file__).resolve().parents[1]), *sys.path]):
    import agent_review_observer as observer


class ReviewObserverTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="rill-reviews-")
        self.addCleanup(folder.cleanup)
        self.project = Path(folder.name).resolve() / "private-tag" / "customers.json"
        self.project.parent.mkdir()
        self.project.write_bytes(b"original")
        self.log = io.StringIO()
        self.observer = observer.Observer(self.project, self.log)

    def call(self, rpc, tool, **arguments):
        params = dict(name=tool, arguments=arguments)
        frame = dict(id=rpc, method="tools/call", params=params)
        self.observer.observe(json.dumps(frame), client=True)

    def reply(self, rpc, **body):
        frame = dict(id=rpc, result=dict(structuredContent=body))
        self.observer.observe(json.dumps(frame), client=False)

    def events(self):
        rows = [json.loads(line) for line in self.log.getvalue().splitlines()]
        previous = 0
        for row in rows:
            self.assertEqual(row.pop("session"), self.observer.session)
            current = row.pop("time")
            self.assertGreaterEqual(current, previous)
            previous = current
        return rows

    def test_replay_and_cancellation_preserve_ordinals_without_identifiers_or_payloads(self):
        self.call("private-rpc", "preview_request", requestID="private-selector")
        self.reply("private-rpc", kind="rill.review", reviewID="PRIVATE-A", summary="private-data")
        self.call(2, "preview_collection")
        body = json.dumps(dict(kind="rill.review", reviewID="private-b"))
        legacy = dict(id=2, result=dict(content=[dict(type="text", text=body)]))
        self.observer.observe(json.dumps(legacy), client=False)
        self.call(3, "cancel_plan", reviewID="private-b")
        self.reply(3, cancelled=True)
        self.call(4, "execute_request", reviewID="private-a")
        self.reply(4, kind="rill.run-result", outcomes=["private-response"])
        self.call(5, "execute_request", reviewID="PRIVATE-A")
        self.reply(5, code="expired", message="private-error")
        self.assertNotIn("private", self.log.getvalue().lower())
        self.assertEqual(
            self.events(),
            [
                dict(event="preview_request"),
                dict(event="result", code="rill.review", ticket=1),
                dict(event="preview_collection"),
                dict(event="result", code="rill.review", ticket=2),
                dict(event="cancel_plan", ticket=2),
                dict(event="result", code="cancelled", ticket=2),
                dict(event="execute_request", ticket=1),
                dict(event="result", code="rill.run-result", ticket=1),
                dict(event="execute_request", ticket=1),
                dict(event="result", code="expired", ticket=1),
            ],
        )

    def test_input_events_do_not_store_values_or_matches(self):
        self.call(1, "check_path_value", value="private-id")
        self.reply(1, matchingRequestIDs=["private-request"])
        self.call(2, "preview_request", inputs=[{"name": "private-field"}])
        self.reply(2, code="inputUnavailable", requestID="private-selector")
        self.assertEqual(
            self.events(),
            [
                dict(event="check_path_value"),
                dict(event="result", code="other"),
                dict(event="preview_request"),
                dict(event="result", code="inputUnavailable"),
            ],
        )

    def test_only_closed_confirmation_categories_are_recorded_for_denials(self):
        for rpc, value in enumerate(
            ["declined", "dismissed", "timedOut", "unavailable", "private"]
        ):
            self.call(rpc, "execute_request", reviewID="private")
            self.reply(rpc, code="denied", confirmation=value, message="private text")
        self.assertNotIn("private", self.log.getvalue())
        self.assertEqual(
            [row["code"] for row in self.events() if row["event"] == "confirmation"],
            ["declined", "dismissed", "timedOut", "unavailable"],
        )

    def test_change_only_on_first_server_form(self):
        replacement = self.project.with_name("replacement.json")
        replacement.write_bytes(b"changed destination")
        form = b'{"id":"private-form","method":"elicitation/create"}'
        self.observer.observe(form, client=True)
        self.observer.observe(b'{"method":"notifications/cancelled"}', client=True)
        self.assertEqual(self.project.read_bytes(), b"original")
        self.observer.observe(form, client=False)
        self.assertFalse(replacement.exists())
        self.assertEqual(self.project.read_bytes(), b"changed destination")
        replacement.write_bytes(b"another destination")
        self.observer.observe(form, client=False)
        self.assertEqual(self.project.read_bytes(), b"changed destination")
        self.assertEqual(replacement.read_bytes(), b"another destination")
        self.assertEqual([r["event"] for r in self.events()], ["cancel", "form", "changed", "form"])

    def test_malformed_or_unrecognized_data_stays_out_of_log(self):
        for frame in (b"\xff", b"null", b"[]", b'{"method":"tools/call","params":42}', b"{"):
            self.observer.observe(frame, client=True)
            self.observer.observe(frame, client=False)
        self.call(1, "private-tool")
        self.reply(1, kind="rill.run-result")
        self.call(2, "list_targets")
        self.reply(2, code="private-code")
        self.assertEqual(
            self.events(), [dict(event="list_targets"), dict(event="result", code="other")]
        )

    def test_relay_preserves_bytes_and_rejects_oversize_before_forwarding(self):
        source = Mock()
        streams = SimpleNamespace(stdin=SimpleNamespace(buffer=source), stdout=Mock())
        for ending in (b"\n", b""):
            server = SimpleNamespace(stdin=io.BytesIO(), stdout=Mock())
            reader = SimpleNamespace(read=Mock(side_effect=[b"abc", b"\r\n1234", b"5" + ending]))
            ready = SimpleNamespace(select=lambda *_: ([source], [], []))
            with patch.multiple(observer, sys=streams, select=ready, os=reader, MAX_FRAME=4):
                with self.assertRaises(SystemExit):
                    observer.relay(server, self.observer)
            self.assertEqual(server.stdin.getvalue(), b"abc\r\n")
        self.assertEqual(self.events(), [])

    def test_reject_unscoped_or_relative_paths_before_launch(self):
        cli = self.project.parent / "RillCLI"
        cli.touch(mode=0o700)
        outside = self.project.parent.parent / "customers.json"
        outside.touch()
        for binary, project in (
            (cli, outside),
            (cli.name, self.project),
            (cli, self.project.name),
            (self.project, self.project),
        ):
            with patch.object(observer.subprocess, "Popen") as launch:
                with patch.object(sys, "argv", ["observer", str(binary), str(project)]):
                    with self.assertRaises(SystemExit):
                        observer.main()
                launch.assert_not_called()
