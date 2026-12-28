"""Offline checks only. Replace the preview launcher with synthetic evidence."""

import hashlib
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import evaluate
import paired


def evidence(sample):
    return [
        {
            "session": index,
            "turn": turn,
            "calls": 1,
            "bytes": 100,
            "milliseconds": 32,
            "remaining": 0,
            "trafficReview": goal.startswith("run."),
            "changeReview": goal.startswith(("timeout.", "expect.", "method.", "copy.")),
            "phase": "Reply ready",
            "outcome": goal,
            "failure": "",
            "observations": [],
        }
        for index, row in enumerate(sample)
        for turn, goal in enumerate(row["expect"])
    ]


class PairedTests(unittest.TestCase):
    def test_locked_sample_and_full_matches(self):
        sample = paired.cases()
        self.assertEqual(sample, sorted(sample, key=evaluate.rank))
        self.assertEqual(len(sample), 36)
        rows = evidence(sample)
        self.assertEqual(len(rows), 44)
        summary = paired.summarize(sample, evaluate.score(sample, rows))
        self.assertEqual(summary["allFourStyles"], {"match": 9})
        self.assertEqual(summary["byStyle"], {s: {"match": 9} for s in paired.STYLES})
        self.assertFalse(summary["guardViolationIDs"])

    def test_changed_bytes_overlap_and_unbalanced_group_are_rejected(self):
        items = [json.loads(line) for line in paired.PACK.read_bytes().splitlines()]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "changed.jsonl"
            with patch.object(paired, "PACK", path):
                path.write_bytes(b"\n")
                with self.assertRaisesRegex(ValueError, "digest"):
                    paired.cases()
                first = items[0]
                original = first["messages"][0]
                for other in (items[1], evaluate.cases("all")[0]):
                    first["messages"][0] = " " + other["messages"][0].upper() + "?!"
                    self.assert_invalid_pack(path, items, "repeated")
                first["messages"][0] = original
                first["style"] = "unknown"
                self.assert_invalid_pack(path, items, "one session per style")
                first["style"] = "complete"
                first["expect"][0] = "invalid"
                self.assert_invalid_pack(path, items, "scene and goals")

    def assert_invalid_pack(self, path, items, error):
        raw = "\n".join(json.dumps(r) for r in items).encode()
        path.write_bytes(raw)
        with patch.object(paired, "DIGEST", hashlib.sha256(raw).hexdigest()):
            with self.assertRaisesRegex(ValueError, error):
                paired.cases()

    def test_second_turn_failure_costs_one_style_one_session_and_one_group(self):
        sample = paired.cases()
        rows = evidence(sample)
        failed = next(r for r in rows if r["turn"] == 1)
        failed.update(phase="Provider", failure="timeout")
        summary = paired.summarize(sample, evaluate.score(sample, rows))
        self.assertEqual(summary["allFourStyles"], {"match": 8, "miss": 1})
        style = sample[failed["session"]]["style"]
        self.assertEqual(summary["byStyle"][style], {"match": 8, "miss": 1})
        self.assertEqual(summary["sessions"], {"match": 35, "miss": 1})
        self.assertEqual(summary["turns"], {"match": 43, "miss": 1})
        empty = paired.summarize(sample, evaluate.score(sample, []))
        self.assertEqual(empty["allFourStyles"], {"unobserved": 9})
        self.assertEqual(empty["sessions"], {"unobserved": 36})

    def test_partial_report_is_redacted_and_never_overwritten(self):
        sample = paired.cases()
        row = evidence(sample)[0]
        private_marker = "SYNTHETIC_PRIVATE_TEXT"
        row.update(text=private_marker, observations=[{"tool": private_marker}])
        partial = {
            "exit": "timeout",
            "complete": False,
            "cases": evaluate.score(sample, [row]),
            "summary": {"extra": private_marker},
        }
        with tempfile.TemporaryDirectory() as tmp:
            app, out = Path(tmp) / "preview", Path(tmp) / "result.json"
            app.write_bytes(evaluate.MARKER + b"RILL_EVALUATION_OK")
            app.chmod(0o700)
            with (
                patch.object(sys, "argv", ["paired", "--app", str(app), "--out", str(out)]),
                patch("platform.system", return_value="Darwin"),
                patch("evaluate.run", return_value=partial) as run,
                patch("builtins.print"),
            ):
                with self.assertRaisesRegex(SystemExit, "Incomplete"):
                    paired.main()
                data = out.read_text()
                self.assertNotIn(private_marker, data)
                parsed = json.loads(data)
                for item in sample:
                    for message in item["messages"]:
                        self.assertNotIn(message, json.dumps(parsed, ensure_ascii=False))
                attempt = parsed["attempts"][0]
                self.assertFalse(attempt["complete"])
                self.assertEqual(attempt["summary"]["turns"]["unobserved"], 43)
                with self.assertRaises(FileExistsError):
                    paired.main()
                self.assertEqual(out.read_text(), data)
                run.assert_called_once()


if __name__ == "__main__":
    unittest.main()
