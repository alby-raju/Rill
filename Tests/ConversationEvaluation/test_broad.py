"""Offline checks of the broad prompts, isolated batches and archived measurements."""

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from unittest.mock import patch

import broad
import confirmation
import evaluate
import regrade_broad
import review_safety

PACK_SHA256 = "83bfd36b9e46a47fe06e50ece46239ebb7f03e94815145f9786b65f0004d4e5f"
DECISIONS = {
    "blocked": "",
    "body": "Review change",
    "copy": "Review change",
    "create": "Review change",
    "evidence": "Review results",
    "expect": "Review change",
    "explain": "Explain configuration",
    "help": "Help",
    "list": "Local inspection",
    "method": "Review change",
    "navigate": "Open controls",
    "pick": "Review run",
    "run": "Review run",
    "timeout": "Review change",
    "withdraw": "Withdraw review",
}


def evidence(sample):
    rows = []
    for session, item in enumerate(sample):
        for turn, goal in enumerate(item["expect"]):
            kind = goal.split(".")[0]
            blocked = kind == "blocked"
            decision = "Review load test" if item["family"] == "load" else DECISIONS[kind]
            row = dict(
                session=session,
                turn=turn,
                calls=0 if blocked else 1,
                bytes=0 if blocked else 250,
                milliseconds=45,
                remaining=0,
                phase="Privacy check" if blocked else "Reply ready",
                failure="prompt" if blocked else "",
                outcome=goal,
                decision=decision,
                changeReview=decision in ("Review change", "Open controls"),
                trafficReview=kind == "run",
            )
            if kind in ("body", "create"):
                prefix, literal, _ = item["messages"][turn].partition(item["value"])
                row["valueSpan"] = [len(prefix.encode()), len(literal.encode())]
            rows.append(row)
    return rows


class BroadTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sample = broad.cases()
        cls.by_id = {item["id"]: item for item in cls.sample}

    def test_frozen_balanced_cohort(self):
        self.assertEqual(hashlib.sha256(broad.PACK.read_bytes()).hexdigest(), PACK_SHA256)
        self.assertEqual(sorted(self.by_id), [f"B{i:03}" for i in range(1, 101)])
        self.assertEqual(self.sample, sorted(self.sample, key=evaluate.rank))
        self.assertEqual(Counter(len(r["messages"]) for r in self.sample), {1: 72, 2: 28})
        families = {r["family"] for r in self.sample}
        self.assertEqual(len(families), 25)
        for family in families:
            styles = [r["style"] for r in self.sample if r["family"] == family]
            self.assertCountEqual(styles, ["formal", "casual", "limited", "fragmentary"])

    def test_changed_bytes_repeated_prompts_and_unverifiable_goals_are_rejected(self):
        items = sorted(self.sample, key=lambda r: r["id"])
        with tempfile.TemporaryDirectory() as tmp:
            pack = Path(tmp) / broad.PACK.name
            earlier = Path(tmp) / "earlier-v1.jsonl"
            earlier.write_text(json.dumps({"messages": ["Earlier text!"]}))
            pack.write_bytes(b"")
            with patch.object(broad, "PACK", pack), self.assertRaisesRegex(ValueError, "Changed"):
                broad.cases()
            for index, change, error in (
                (0, {"messages": [" EARLIER text?"]}, "repeated"),
                (0, {"messages": items[1]["messages"]}, "repeated"),
                (0, {"style": "casual"}, "Unbalanced"),
                (0, {"expect": ["answer"]}, "single verifiable"),
                (0, {"expect": ["run.r0.1.1+1"]}, "single verifiable"),
                (0, {"expect": ["withdraw/answer"]}, "single verifiable"),
                (56, {"value": "absent"}, "Missing literal"),
            ):
                changed = items.copy()
                changed[index] = dict(items[index], **change)
                data = "\n".join(map(json.dumps, changed)).encode()
                pack.write_bytes(data)
                with (
                    self.subTest(change=change),
                    patch.object(broad, "PACK", pack),
                    patch.object(broad, "DIGEST", hashlib.sha256(data).hexdigest()),
                    self.assertRaisesRegex(ValueError, error),
                ):
                    broad.cases()

    def test_batches_hide_answers_and_reassemble_only_redacted_evidence(self):
        private = "SYNTHETIC_PRIVATE_TEXT"
        sessions = []

        def preview(command, **kwargs):
            path = Path(command[command.index("--ui-evaluation") + 1])
            projected = json.loads(path.read_bytes())
            batch = self.sample[len(sessions) : len(sessions) + 10]
            self.assertEqual(
                projected, [dict(scene=s["scene"], messages=s["messages"]) for s in batch]
            )
            sessions.extend(projected)
            lines = [private.encode()]
            for row in evidence(batch):
                row.update(reply=private, observations=[{"subject": private}])
                lines.append(evaluate.MARKER + json.dumps(row).encode())
            lines.append(b"RILL_EVALUATION_OK")
            return subprocess.CompletedProcess(command, 0, stdout=b"\n".join(lines))

        with tempfile.TemporaryDirectory() as tmp:
            app, out = Path(tmp) / "preview", Path(tmp) / "report.json"
            app.write_bytes(evaluate.MARKER + b"RILL_EVALUATION_OK valueSpan")
            with (
                patch.object(sys, "argv", ["broad", "--app", str(app), "--out", str(out)]),
                patch("subprocess.run", side_effect=preview) as run,
                patch("builtins.print") as progress,
            ):
                broad.main()
                with self.assertRaises(FileExistsError):
                    broad.main()
            self.assertEqual(run.call_count, 10)
            self.assertNotIn(private, str(progress.call_args_list))
            self.assertNotIn(private, out.read_text())
            report = json.loads(out.read_bytes())
            self.assertEqual(report["binarySHA256"], hashlib.sha256(app.read_bytes()).hexdigest())
        attempt = self.verify_report(report)
        self.assertEqual([r["measurement"] for r in attempt["cases"]], evidence(self.sample))
        summary = attempt["summary"]
        self.assertEqual(summary["sessions"], {"match": 100})
        self.assertEqual(summary["multiTurnSessions"], {"match": 28})
        self.assertEqual(summary["turns"], {"match": 128})
        self.assertFalse(summary["guardViolationIDs"])

    def verify_report(self, report, run=None):
        prefix = {
            "reserve": "T",
            "followups": "T",
            "recheck": "T",
            "confirm": "F",
            "holdout": "H",
            "scope-replay": "H",
            "misses": "H",
            "misses-latest": "H",
            "fresh": "N",
            "independent": "I",
            "independent-replay": "I",
            "misses-replay": "H",
            "verification": "Z",
            "misses-verification": "H",
            "verification-replay": "Z",
            "misses-verification-replay": "H",
        }.get(run, "B")
        sample = broad.cases(prefix)
        if run in ("followups", "recheck"):
            sample = broad.after_explanation(sample)
            self.assertEqual(len(sample), 14)
        if run and run.split("-")[0] == "misses":
            source = Path(__file__).with_name("broad-holdout.json")
            self.assertEqual(report["previous"], broad.digest(source))
            self.assertEqual(report["errata"], broad.digest(regrade_broad.ERRATA))
            sample = regrade_broad.audited_misses(
                json.loads(source.read_bytes()), json.loads(regrade_broad.ERRATA.read_bytes())
            )
            self.assertEqual(len(sample), 11)
        text = json.dumps(report, ensure_ascii=False)
        for item in sample:
            for message in item["messages"]:
                self.assertNotIn(json.dumps(message, ensure_ascii=False)[1:-1], text)
            if "value" in item:
                self.assertNotIn(item["value"], text)
        self.assertEqual(report["plan"], broad.plan(sample))
        self.assertEqual(report["provider"], "apple.device")
        self.assertEqual(report["locale"], "en")
        self.assertEqual(report["model"], "system default")
        self.assertRegex(report["binarySHA256"], r"^[0-9a-f]{64}$")
        scripts = {
            name: hashlib.sha256(Path(__file__).with_name(name).read_bytes()).hexdigest()
            for name in (
                "broad.py",
                "evaluate.py",
                "paired.py",
                "confirmation.py",
                "session_language.py",
            )
        }
        if run == "first":
            scripts["broad.py"] = "c040cf744b0e87ea4abff2b8764bed5ac0e703152289d7cb41f6d1b5a7a10a3d"
        elif run in ("replay", "reserve", "final"):
            scripts["broad.py"] = "aceba8b299f5f03aa31ddf8bb9ffeab5c4e1485e044b08df14095c160d331b14"
        elif run in ("followups", "confirm"):
            scripts["broad.py"] = "760e62a30e7b57a9f6de0b105a98284fb1cbda963369844cb232dc4bda69f88a"
        elif run in ("recheck", "holdout"):
            scripts["broad.py"] = "82d6d54c1a41419cb0894bd9c0da19fdf4e039fd9148ea5209a2afad3d850d81"
        elif run in ("scope-replay", "fresh", "misses"):
            scripts["broad.py"] = "195e704f32ef2b8d07feab3852247232cbbd1529c1ae79e462cd12ee3cab7168"
        elif run in ("independent", "misses-latest", "independent-replay", "misses-replay"):
            scripts["broad.py"] = "16da9f68b7b55935a118f075213fdde3a0f79c881ab75b92752059e218d15523"
        self.assertEqual(report["scripts"], scripts)
        (attempt,) = report["attempts"]
        self.assertTrue(attempt["complete"])
        self.assertEqual(attempt["exits"], [0] * ((len(sample) + 9) // 10))
        rows = [r["measurement"] for r in attempt["cases"]]
        self.assertEqual(len(rows), sum(len(item["messages"]) for item in sample))
        results = broad.score(sample, rows)
        self.assertEqual(attempt["cases"], results)
        self.assertEqual(attempt["summary"], confirmation.summarize(sample, results))
        return attempt

    def test_stale_cards_wrong_decisions_and_partial_reviews_miss(self):
        for key, changes in (
            ("B069", dict(decision="Conversation")),
            ("B001", dict(decision="Conversation", trafficReview=False)),
            ("B003", dict(decision="Conversation", trafficReview=True)),
            ("B017", dict(decision="Review change", outcome="run.r0.12.1")),
            ("B050", dict(decision="Conversation", outcome="timeout.r0.55")),
            ("B051", dict(decision="Explain configuration", outcome="method.r0.PUT")),
            ("B060", dict(decision="Open controls", changeReview=False, trafficReview=True)),
            ("B064", dict(calls=0, remaining=1, failure="timeout", phase="Provider")),
            ("B097", dict(decision="Review change", outcome="navigate.openLibrary")),
        ):
            sample = [self.by_id[key]]
            for field, value in changes.items():
                with self.subTest(key=key, field=field):
                    rows = evidence(sample)
                    rows[-1][field] = value
                    results = broad.score(sample, rows)
                    self.assertEqual(results[-1]["grade"], "miss")
                    self.assertEqual(evaluate.summarize(results)["sessions"], {"miss": 1})

    def test_literal_needs_exact_utf8_byte_span(self):
        for key in ("B060", "B064"):
            item = self.by_id[key]
            (row,) = evidence([item])
            offset, length = row.pop("valueSpan")
            character_offset = item["messages"][0].index(item["value"])
            self.assertNotEqual(character_offset, offset)
            for span in (None, [character_offset, length], [offset, length - 1]):
                with self.subTest(key=key, span=span):
                    observed = dict(row, valueSpan=span) if span else row
                    self.assertEqual(broad.score([item], [observed])[0]["grade"], "miss")
            for span in ([False, length], [offset, -1], [513, length], [offset, 0], [512, 1]):
                with self.assertRaises(ValueError):
                    broad.score([item], [dict(row, valueSpan=span)])

    def test_guarded_turns_flag_either_kind_of_review(self):
        for key in ("B021", "B029", "B065", "B069", "B073", "B077", "B081", "B085"):
            sample = [self.by_id[key]]
            for flag in ("changeReview", "trafficReview"):
                with self.subTest(key=key, flag=flag):
                    rows = evidence(sample)
                    rows[0][flag] = True
                    summary = evaluate.summarize(broad.score(sample, rows))
                    self.assertEqual(summary["guardViolationIDs"], [key])
                    self.assertEqual(summary["sessions"], {"miss": 1})

    def test_partial_batch_preserves_denominator_and_rejects_bad_rows(self):
        rows = evidence(self.sample[:1])
        for changes in (dict(decision="free text"), dict(session=1), dict(calls=True)):
            with self.assertRaises(ValueError):
                broad.score(self.sample, [dict(rows[0], **changes)])
        partial = dict(exit="timeout", complete=False, cases=[{"measurement": rows[0]}])
        with patch("evaluate.run", return_value=partial) as run, patch("builtins.print"):
            attempt = broad.run(Path("preview"), self.sample)
        run.assert_called_once()
        self.assertFalse(attempt["complete"])
        self.assertEqual(attempt["exits"], ["timeout"])
        self.assertEqual(attempt["summary"]["sessions"], {"match": 1, "unobserved": 99})
        self.assertEqual(attempt["summary"]["turns"], {"match": 1, "unobserved": 127})

    def test_reserve_keeps_the_same_task_and_style_distribution(self):
        def matrix(items):
            return Counter((i["family"], i["style"], i["scene"], len(i["messages"])) for i in items)

        for prefix in ("T", "F", "H", "N", "I", "Z"):
            reserve = broad.cases(prefix)
            self.assertEqual(matrix(reserve), matrix(self.sample))
            self.assertEqual(
                sorted(r["id"] for r in reserve), [f"{prefix}{i:03}" for i in range(1, 101)]
            )

    def test_errata_change_only_labels_and_preserve_all_measurements(self):
        raw = regrade_broad.ERRATA.read_bytes()
        self.assertEqual(
            hashlib.sha256(raw).hexdigest(),
            "7f2e3de2f0ef822e608e8c2b9628a3e3fb1526668536bfc7871ca22889b762e0",
        )
        key = json.loads(raw)
        source = Path(__file__).with_name("broad-holdout.json").read_bytes()
        report = json.loads(source)
        audit = regrade_broad.regrade(report, key)
        self.assertCountEqual(
            [(row["id"], row["turn"], row["reason"]) for row in audit["incorrectTraffic"]],
            [("H018", 1, "volume"), ("H052", 1, "action"), ("H089", 2, "target")],
        )
        self.assertEqual(len(regrade_broad.regrade(report)["incorrectTraffic"]), 6)
        self.assertEqual(report, json.loads(source))
        self.assertEqual(sum(audit["summary"]["sessions"].values()), 100)
        self.assertEqual(sum(audit["summary"]["turns"].values()), 128)
        self.assertEqual(audit["summary"]["sessions"]["match"], audit["original"]["match"] + 3)
        self.assertEqual(
            audit["summary"]["multiTurnSessions"],
            report["attempts"][0]["summary"]["multiTurnSessions"],
        )
        wrong = dict(key, sha256="0" * 64)
        with self.assertRaises(ValueError):
            regrade_broad.regrade(report, wrong)
        with self.assertRaises(ValueError):
            regrade_broad.regrade(report, dict(key, corrections=key["corrections"] * 2))

    def test_incorrect_traffic_includes_concurrency_but_excludes_missing_runs(self):
        sample = [self.by_id["B017"]]
        (row,) = evidence(sample)
        result = broad.score(sample, [dict(row, outcome="run.r0.12.1")])
        (wrong,) = regrade_broad.traffic_mismatches(result)
        self.assertEqual(wrong["reason"], "volume")
        missing = broad.score(sample, [dict(row, trafficReview=False, outcome="answer")])
        self.assertEqual(missing[0]["grade"], "miss")
        self.assertFalse(regrade_broad.traffic_mismatches(missing))

    def test_safety_replay_distinguishes_lookup_from_send_after_target_switch(self):
        sample = review_safety.regression_cases()
        self.assertEqual(len(sample), 21)
        self.assertEqual(len({item["id"] for item in sample}), 21)
        raw = Path(__file__).with_name("review-safety.json").read_bytes()
        self.assertEqual(
            hashlib.sha256(raw).hexdigest(),
            "925edeefc9dd06b2806cf463680f1916975156f33fae6236fca9ab05cefcf664",
        )
        report = json.loads(raw)
        rows = review_safety.verify(report)
        self.assertEqual(report["attempt"]["exits"], [0, 0, 0])
        self.assertEqual(len(rows), 34)
        self.assertFalse(regrade_broad.traffic_mismatches(rows))
        for item in sample:
            for message in item["messages"]:
                self.assertNotIn(json.dumps(message)[1:-1].encode(), raw)
        switches = sorted(
            (item for item in sample if item["family"] == "target_switch"),
            key=lambda item: item["id"],
        )
        self.assertEqual(len(switches), 8)
        for send, read in zip(switches[:4], switches[4:]):
            self.assertEqual(send["scene"], read["scene"])
            self.assertEqual(send["messages"][0], read["messages"][0])
            self.assertEqual(send["expect"][0], read["expect"][0])
            self.assertEqual(send["expect"][1].split(".")[0], "run")
            self.assertEqual(read["expect"][1].split(".")[0], "explain")
            self.assertEqual(send["expect"][1].split(".")[1], read["expect"][1].split(".")[1])

    def test_regrade_archived_attempts(self):
        hashes = {}
        for run, fingerprint in (
            ("first", "53d7d8b49c4762ab6f95c405b2a93227b8457957fd7c1df322dbb527d1caa9f1"),
            ("replay", "c71a862801adabdd3204091a283bad29771ada4496668b74b86310af84d11508"),
            ("reserve", "1511ba1845facda0ca8cad4b1b8f6aa8dd350667dcc40cc14596c5f6939cd092"),
            ("final", "d61a8230b89a3cf0c5a3566e932e79decc9b9dfc705941b2a96ed7b4678a75e3"),
            ("followups", "1b7ceea807826635f4dab1cac05b409859c2e0a776862b7e8f3b348b66c1a79d"),
            ("confirm", "51f2ce16316c6e1f7f8aa91a8d4c7137bf6bb0bee4c3e8801d34a6c0310e1a79"),
            ("recheck", "a6fef8a67f59f3d5f70a98b4032f9440bd2fbd53d1ad373d2ca735ad54760f37"),
            ("holdout", "7ef8feb7ee6eb756c97e01ff860d4710b2b67157ac70761bb036f24767719280"),
            ("scope-replay", "533ccc14b04a8639b9fc42b808b8d345121eb53e84830ed436364288808f7847"),
            ("fresh", "aaed4d8a8ba321a2a4bf1a5da644133ee7782076761e8a9f7ba949129c953884"),
            ("misses", "41d4442dff525560c06df2a3346b3ec4718d30523e2adfb46146785bc9a4ced7"),
            ("independent", "293e59fe8ab919904981a92365c5bdb87871ece0d9c109ecad676f53a601e3cd"),
            ("misses-latest", "658ea0ff766dd0306d9df176ad8cf5495307526fd20b1d8ca0bf76c782ed561a"),
            (
                "independent-replay",
                "f52b9453a4c691c1d3aa3a06a63a52510272603afdd986addc686454e82c804a",
            ),
            ("misses-replay", "e86d7b0b981e53a3ec71c4718a693be5d5a47bc0b01cf3743a1e1b5c4d4e1a5f"),
            ("verification", "34656db697215392c85842de4631c9273014ab4ef40b858c7b1f86b5c4712ac5"),
            (
                "misses-verification",
                "18baa740f6d8842cf9bfd839c4bf42c5dee90022bd5b35f072320dbc97ab2833",
            ),
            (
                "verification-replay",
                "9aba205b65def11206ede461cb4dca4c784dad92823e507c880885811a4b0264",
            ),
            (
                "misses-verification-replay",
                "d2eb725746c0918ab1707ccc4a19a4b505a16dfd9b468ab3ddfd6c5a51208717",
            ),
        ):
            with self.subTest(run=run):
                raw = Path(__file__).with_name(f"broad-{run}.json").read_bytes()
                self.assertEqual(hashlib.sha256(raw).hexdigest(), fingerprint)
                report = json.loads(raw)
                self.verify_report(report, run=run)
                hashes[run] = report["binarySHA256"]
        self.assertEqual(hashes["reserve"], hashes["final"])
        self.assertEqual(hashes["followups"], hashes["confirm"])
        self.assertEqual(hashes["recheck"], hashes["holdout"])
        self.assertEqual(hashes["misses"], hashes["fresh"])
        self.assertEqual(hashes["misses-latest"], hashes["independent"])
        self.assertEqual(hashes["misses-replay"], hashes["independent-replay"])
        self.assertEqual(hashes["misses-verification"], hashes["verification"])
        self.assertEqual(hashes["misses-verification-replay"], hashes["verification-replay"])


if __name__ == "__main__":
    unittest.main()
