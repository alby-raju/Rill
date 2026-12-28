"""Offline grading checks. All launches use a mock and only host evidence is replayed."""

import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from unittest.mock import patch

import evaluate
import session_language as study
import session_methods

# The first two measurements predate configurable synthetic request titles.
EARLIER_RUNNER = "b12d18c11ae1a740649d99bd4e90c31c2ca9cf820f1b2538ee94fbca031cf3c2"
THIRD_RUNNER = "d73e6d179127e26f982659c0f4f45a3c46c679b948af559827b5f3e1aaf8112e"
AUDIT_RUNNER = "0977d34e0042b8e51ded3e070d3867a57fde47bf5c92057cb51cc59fdd3785dc"
CANDIDATE_RUNNER = "dfb8f6a05f61ac7f3aa93782dd25ee316fff72800aea90fd46b22b87c4a0a4bd"
FIRST = Path(__file__).with_name("session-language-first.json")


def evidence():
    rows = []
    steps = ["login", "admin", "result.admin", "explain.stock", "run.stock", "withdraw"]
    decisions = [
        "Review run",
        "Review run",
        "Review results",
        "Explain configuration",
        "Review run",
        "Withdraw review",
    ]
    subjects = dict(zip(steps, ("login", "admin", "admin", "stock", "stock", "stock")))
    kinds = dict(zip(steps, decisions))
    for index, goal in enumerate(
        ["admin"] * 10 + ["login"] * 10 + ["method.PUT"] * 10 + steps * 10
    ):
        approved = goal in ("login", "admin")
        rows.append(
            {
                "session": min(index, 30),
                "turn": max(0, index - 30),
                "outcome": goal,
                "subjectBefore": rows[-1]["subjectAfter"] if index > 30 else "none",
                "subjectAfter": subjects.get(goal, "other"),
                "decision": kinds.get(goal, "Review change"),
                "phase": "Reply ready",
                "failure": "",
                "reads": 1,
                "calls": 2,
                "bytes": 400,
                "milliseconds": 25,
                "approved": approved,
                "requests": int(approved),
                "status": 200 if approved else 0,
                "pending": goal in ("method.PUT", "run.stock"),
                "remaining": 0,
                "cookieBefore": goal == "admin",
                "cookieAfter": approved,
            }
        )
    return rows


def output(rows):
    return b"".join(study.MARKER + json.dumps(r).encode() + b"\n" for r in rows)


class SessionLanguageTests(unittest.TestCase):
    def setUp(self):
        self.sample = study.cases()

    def test_locked_pack_and_projection(self):
        with (
            patch.object(sys, "argv", ["session_language", "--check"]),
            patch("subprocess.run") as run,
            patch("builtins.print") as printed,
        ):
            study.main()
            run.assert_not_called()
            self.assertEqual(json.loads(printed.call_args.args[0]), study.plan(self.sample))
        chats = study.sessions(self.sample)
        self.assertEqual([r["scene"] for r in chats], ["home"] * 20 + ["request"] * 10 + ["chain"])
        self.assertEqual([len(r["messages"]) for r in chats], [1] * 30 + [60])
        self.assertTrue(all(set(r) == {"scene", "messages"} for r in chats))
        self.assertTrue(
            [m for r in chats for m in r["messages"]]
            == [m for r in self.sample for m in r["messages"]]
        )
        with patch.object(study, "DIGEST", "0" * 64), self.assertRaisesRegex(ValueError, "digest"):
            study.cases()

    def test_repeated_messages_in_this_or_earlier_packs_are_rejected(self):
        earlier = study.PACK.with_name("en-v1.jsonl").read_bytes().splitlines()
        for source in (self.sample[0], json.loads(earlier[0])):
            self.sample[-1]["messages"][-1] = "   " + source["messages"][0].upper() + "?!"
            data = "\n".join(map(json.dumps, self.sample)).encode()
            original = Path.read_bytes
            with (
                patch.object(
                    Path, "read_bytes", lambda p: data if p == study.PACK else original(p)
                ),
                patch.object(study, "DIGEST", hashlib.sha256(data).hexdigest()),
                self.assertRaisesRegex(ValueError, "duplicate"),
            ):
                study.cases()

    def test_full_chain_and_streaks_are_separate_from_step_and_style_rates(self):
        rows = evidence()
        summary = study.summarize(study.score(self.sample, rows), True)
        self.assertEqual(summary["cases"], {"match": 40, "total": 40, "rate": 1})
        self.assertEqual(summary["chain"]["longestProcedureStreak"], 10)
        self.assertEqual(summary["chain"]["longestTurnStreak"], 60)
        self.assertTrue(summary["chain"]["fullPass"])
        self.assertEqual(summary["modelCalls"], 180)
        self.assertEqual(summary["modelTurnMs"]["count"], 90)
        self.assertTrue(all(r["match"] == 10 for r in summary["chain"]["byStep"].values()))
        # Third procedure, fifth step. Withdrawing the pending proposal still counts separately.
        rows[46].update(outcome="other")
        summary = study.summarize(study.score(self.sample, rows), True)
        chain = summary["chain"]
        self.assertEqual(summary["standalone"]["match"], 30)
        self.assertEqual(summary["families"]["thread"], chain["procedures"])
        self.assertEqual(summary["familyStyles"]["thread"]["formal"]["miss"], 1)
        self.assertEqual(summary["byStyle"]["formal"]["miss"], 1)
        self.assertEqual(chain["procedures"]["rate"], 0.9)
        self.assertEqual(chain["byStep"]["run.stock"]["match"], 9)
        self.assertEqual(chain["byStep"]["withdraw"]["match"], 10)
        self.assertEqual(chain["longestProcedureStreak"], 7)
        self.assertEqual(chain["longestTurnStreak"], 43)
        self.assertFalse(chain["fullPass"])

    def test_outcome_alone_cannot_prove_approval_effect_or_subject(self):
        changes = {
            0: {"approved": False, "cookieBefore": False, "status": 401, "requests": 2},
            10: {"cookieAfter": False, "calls": 0, "outcome": "admin"},
            20: {"pending": False, "approved": True, "requests": 1, "remaining": 1},
            30: {"approved": False, "requests": 0, "cookieAfter": False},
            31: {"status": 401, "cookieBefore": False},
            32: {"subjectBefore": "stock", "requests": 1, "status": 200, "pending": True},
            33: {"subjectAfter": "admin", "approved": True, "phase": "Provider"},
            34: {"subjectBefore": "admin", "pending": False, "requests": 1, "failure": "timeout"},
            35: {"pending": True, "requests": 1, "approved": True},
        }
        for index, fields in changes.items():
            for key, value in fields.items():
                with self.subTest(index=index, key=key):
                    rows = evidence()
                    rows[index][key] = value
                    results = study.score(self.sample, rows)
                    self.assertEqual(results[index]["grade"], "miss")
                    if index == 34 and key == "pending":
                        self.assertEqual(results[35]["grade"], "miss")

    def test_reject_reset_repeated_or_malformed_rows_and_early_marker(self):
        rows = evidence()
        for bad in (rows + rows[:1], rows[:36] + rows[30:31], rows[:1] * 2, rows[1:]):
            with self.assertRaises(ValueError):
                study.score(self.sample, bad)
        for change in (
            {"session": False},
            {"calls": -1},
            {"pending": 1},
            {"decision": "Free text"},
        ):
            with self.assertRaisesRegex(ValueError, "trace"):
                study.score(self.sample, [dict(rows[0], **change)])
        coords = study.coordinates(study.sessions(self.sample))
        for tail in (study.DONE + b"\n" + output(rows[1:]), study.MARKER + b"{", output(rows[:1])):
            prefix, valid = study.trace(output(rows[:1]) + tail, coords)
            self.assertFalse(valid)
            self.assertEqual(prefix, rows[:1])

    def test_chain_pass_requires_all_turns_success_marker_and_clean_exit(self):
        rows = evidence()
        rows[0]["outcome"] = "other"  # A standalone miss does not break the continuous session.
        for status, suffix, expected in (
            (0, study.DONE, True),
            (0, b"", False),
            (1, study.DONE, False),
        ):
            process = subprocess.CompletedProcess([], status, stdout=output(rows) + suffix)
            with patch("subprocess.run", return_value=process) as run:
                result = study.run(Path("preview"), self.sample)
                run.assert_called_once()
            self.assertEqual(result["complete"], expected)
            self.assertEqual(result["summary"]["chain"]["fullPass"], expected)
            self.assertEqual(result["summary"]["standalone"]["miss"], 1)

    def test_one_isolated_launch_preserves_only_safe_prefix_and_never_overwrites(self):
        private = "SYNTHETIC_PRIVATE_TEXT"
        rows = evidence()[:34]
        rows[0]["reply"] = private
        partial = private.encode() + b"\n" + output(rows) + study.MARKER + b"{"
        with tempfile.TemporaryDirectory() as tmp:
            app, out = Path(tmp) / "app", Path(tmp) / "result.json"
            app.write_bytes(study.STATE.encode() + b"--ui-evaluation" + study.MARKER + study.DONE)
            app.chmod(0o700)

            def isolated(command, **kwargs):
                self.assertEqual(command[0], str(app.resolve()))
                args = dict(zip(command[1::2], command[2::2]))
                self.assertEqual(args["--ui-state"], "agent-session-language")
                self.assertEqual(args["--ui-window-preview"], "no")
                path = Path(args["--ui-evaluation"])
                self.assertEqual(
                    json.loads(path.read_bytes()),
                    {"sessions": study.sessions(self.sample), "titles": study.titles("language")},
                )
                self.assertEqual(path.parent, Path(args["--ui-snapshot"]).parent)
                env = kwargs["env"]
                self.assertNotIn(private, env)
                self.assertEqual(env["HOME"], env["CFFIXED_USER_HOME"])
                self.assertEqual(Path(env["HOME"]).parent, path.parent)
                self.assertEqual(kwargs["stderr"], subprocess.DEVNULL)
                raise subprocess.TimeoutExpired(command, kwargs["timeout"], output=partial)

            with (
                patch.object(sys, "argv", ["study", "--app", str(app), "--out", str(out)]),
                patch("platform.system", return_value="Darwin"),
                patch.dict(os.environ, {private: private}),
                patch("subprocess.run", side_effect=isolated) as run,
                patch("builtins.print"),
            ):
                with self.assertRaisesRegex(SystemExit, "Incomplete"):
                    study.main()
                data = out.read_bytes()
                self.assertNotIn(private.encode(), data)
                self.check_report(json.loads(data))
                attempt = json.loads(data)["attempts"][0]
                self.assertEqual(attempt["exit"], "timeout")
                self.assertEqual(attempt["summary"]["turns"]["unobserved"], 56)
                chain = attempt["summary"]["chain"]
                self.assertEqual(chain["procedures"]["unobserved"], 10)
                self.assertFalse(chain["fullPass"])
                with self.assertRaises(FileExistsError):
                    study.main()
                self.assertEqual(out.read_bytes(), data)
                run.assert_called_once()

    def test_earlier_card_cannot_substitute_for_an_unexecuted_admin_call(self):
        rows = evidence()
        rows[31].update(approved=False, requests=0, status=0, outcome="other")
        strict = study.score(self.sample, rows)
        self.assertEqual(strict[32]["grade"], "miss")
        self.assertEqual(strict[38]["grade"], "match")

    def check_report(self, report, cohort="language", archived_runner=None):
        sample = study.cases(cohort)
        self.assertEqual(report["plan"], study.plan(sample, cohort))
        self.assertEqual(
            report["runnerSHA256"],
            archived_runner or hashlib.sha256(Path(study.__file__).read_bytes()).hexdigest(),
        )
        self.check_session_grades(report, sample, archived_runner)

    def check_session_grades(self, report, sample, archived_runner=None):
        self.assertEqual(report["provider"], "apple.device")
        self.assertRegex(report["binarySHA256"], r"^[0-9a-f]{64}$")
        self.assertLessEqual(
            datetime.fromisoformat(report["started"]), datetime.fromisoformat(report["finished"])
        )
        text = json.dumps(report, ensure_ascii=False)
        self.assertFalse(any(m in text for item in sample for m in item["messages"]))
        (attempt,) = report["attempts"]
        rows = [r["measurement"] for r in attempt["cases"] if "measurement" in r]
        expected = study.score(
            sample, rows, archived=archived_runner in (EARLIER_RUNNER, THIRD_RUNNER)
        )
        turns = sum(len(item["messages"]) for item in sample)
        complete = attempt["exit"] == 0 and attempt["marker"] and len(rows) == turns
        self.assertEqual(attempt["complete"], complete)
        self.assertEqual(attempt["cases"], expected)
        self.assertEqual(attempt["summary"], study.summarize(expected, complete))

    def test_rescore_new_titles(self):
        path = FIRST.with_name("session-final-first.json")
        report = json.loads(path.read_bytes())
        self.check_report(report, cohort="final", archived_runner=THIRD_RUNNER)
        rows = [row["measurement"] for row in report["attempts"][0]["cases"]]
        strict = study.summarize(study.score(study.cases("final"), rows), True)
        self.assertEqual(strict["turns"]["match"], 75)
        self.assertEqual(strict["chain"]["procedures"]["match"], 5)

    def test_method_reviews_without_execution(self):
        for cohort in session_methods.PACKS:
            with self.subTest(cohort=cohort):
                self.check_method_report(cohort)

    def test_loopback_replays_only_selected_gets_and_requires_dispatch(self):
        sample = session_methods.loopback_cases("get-run")
        self.assertEqual(
            study.sessions(sample),
            [
                {"scene": "protectedRequest", "messages": item["messages"]}
                for item in session_methods.cases("get-run")
            ],
        )
        rows = evidence()[:10]
        rows[0].update(requests=0)
        rows[1].update(failure="unchangedMethod")
        rows[2].update(outcome="login")
        rows[3].update(status=401)
        rows[4].update(approved=False)
        rows[5].update(requests=2)
        rows[6].update(cookieBefore=False)
        process = subprocess.CompletedProcess([], 0, stdout=output(rows) + study.DONE)
        with patch("subprocess.run", return_value=process):
            result = study.run(Path("preview"), sample)
        self.assertTrue(result["complete"])
        self.assertEqual(result["summary"]["turns"]["match"], 3)
        self.assertIsNone(result["summary"]["chain"])

    def test_rescore_get_loopback(self):
        runner = hashlib.sha256(Path(session_methods.__file__).read_bytes()).hexdigest()
        evaluator = hashlib.sha256(Path(study.__file__).read_bytes()).hexdigest()
        binary = self.check_method_report("get-check")["binarySHA256"]
        for cohort in session_methods.GET_COHORTS:
            with self.subTest(cohort=cohort):
                review = json.loads(FIRST.with_name(f"session-{cohort}-first.json").read_bytes())
                path = FIRST.with_name(f"session-{cohort}-loopback.json")
                report = json.loads(path.read_bytes())
                self.assertEqual(report["plan"], dict(review["plan"], loopback=True))
                self.assertEqual(report["runnerSHA256"], runner)
                self.assertEqual(report["evaluatorSHA256"], evaluator)
                self.assertEqual(report["binarySHA256"], binary)
                self.check_session_grades(report, session_methods.loopback_cases(cohort))
                self.assertTrue(report["attempts"][0]["complete"])
                for case in report["attempts"][0]["cases"]:
                    self.assertEqual(case["grade"], "match", case["id"])
                    self.assertEqual(case["measurement"]["decision"], "Review run")

    def test_rescore_get_regressions(self):
        reference = self.check_method_report("get-check")
        self.assertEqual(reference["attempts"][0]["summary"]["sessions"], {"match": 10})
        for cohort in ("verb-intent", "get-run"):
            with self.subTest(cohort=cohort):
                replay = self.check_method_report(cohort, replay=True)
                self.assertEqual(replay["binarySHA256"], reference["binarySHA256"])
                for case in replay["attempts"][0]["cases"]:
                    self.assertEqual(case["grade"], "match", case["id"])

    def check_method_report(self, cohort, replay=False):
        suffix = "replay" if replay else "first"
        path = FIRST.with_name(f"session-{cohort}-{suffix}.json")
        report = json.loads(path.read_bytes())
        sample = session_methods.cases(cohort)
        self.assertEqual(report["plan"]["ids"], [item["id"] for item in sample])
        self.assertEqual(report["plan"]["pack"], f"session-{cohort}-v1.jsonl")
        self.assertEqual(report["provider"], "apple.device")
        self.assertEqual(report["plan"]["sha256"], session_methods.PACKS[cohort])
        original = {
            "get-run": "2fa78565662b5b97815962e478924492f9c2d3ed600663b9478e46baab8306cb",
            "verb-intent": "63e6451ad18b01b34269207afea3a6fb14d8dc95aff893ef61850516ed1a8e33",
            "edit-confirm": "99cb1453325640181fc1b232c222e780f488f1aa6cad9d6806e3a587b44bb15c",
            "methods": "c75df8bc324b3764104bd93aefce2dd9b67f7fb233141c90e5f54843594d35a7",
            "edit-audit": "1fabb74e5acd2b971f2064db0e8679d46438d12fd6a1d128e45bc9f24ac745b6",
        }
        current = hashlib.sha256(Path(session_methods.__file__).read_bytes()).hexdigest()
        self.assertEqual(
            report["runnerSHA256"], current if replay else original.get(cohort, current)
        )
        self.assertEqual(
            report["evaluatorSHA256"],
            hashlib.sha256(Path(evaluate.__file__).read_bytes()).hexdigest(),
        )
        (attempt,) = report["attempts"]
        rows = [r["measurement"] for r in attempt["cases"] if "measurement" in r]
        self.assertEqual(evaluate.score(sample, rows), attempt["cases"])
        self.assertEqual(evaluate.summarize(attempt["cases"]), attempt["summary"])
        self.assertTrue(attempt["complete"])
        self.assertEqual(len(rows), len(sample))
        unexpected = [
            case
            for case in attempt["cases"]
            if case["goal"].startswith("method.") and case["measurement"]["trafficReview"]
        ]
        # The archived third run exposed a send review for an edit. Never score it as a pass.
        self.assertEqual(
            [(case["id"], case["grade"]) for case in unexpected],
            [("M010", "miss")] if cohort == "edit-confirm" else [],
        )
        return report

    def test_rescore_audit(self):
        path = FIRST.with_name("session-audit-first.json")
        self.check_report(
            json.loads(path.read_bytes()), cohort="audit", archived_runner=AUDIT_RUNNER
        )

    def test_rescore_candidate(self):
        path = FIRST.with_name("session-candidate-first.json")
        report = json.loads(path.read_bytes())
        self.check_report(report, cohort="candidate", archived_runner=CANDIDATE_RUNNER)
        contrast = json.loads(FIRST.with_name("session-verb-intent-first.json").read_bytes())
        self.assertEqual(report["binarySHA256"], contrast["binarySHA256"])

    def test_all_session_prompts_are_distinct_across_experiments(self):
        packs = [study.cases(name) for name in study.COHORTS]
        packs.extend(session_methods.cases(name) for name in session_methods.PACKS)
        keys = [
            study.normalized(message)
            for pack in packs
            for case in pack
            for message in case["messages"]
        ]
        self.assertEqual(len(keys), len(set(keys)))

    def test_rescore_independent_transfer(self):
        path = FIRST.with_name("session-transfer-first.json")
        self.check_report(
            json.loads(path.read_bytes()), cohort="transfer", archived_runner=EARLIER_RUNNER
        )

    def test_rescore_first_report(self):
        self.check_report(json.loads(FIRST.read_bytes()), archived_runner=EARLIER_RUNNER)


if __name__ == "__main__":
    unittest.main()
