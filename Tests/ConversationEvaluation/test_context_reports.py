"""Re-score every controller report with the original strict grading rules."""

import hashlib
import json
import unittest
from pathlib import Path

import blind
import confirmation
import evaluate
import holdout
import independent
import paired
import replay
import validation


class ContextReportTests(unittest.TestCase):
    def verify_build(self, reports):
        builds = set()
        for name, runner in reports:
            with self.subTest(name=name):
                sample = replay.transfer() if runner is replay else runner.cases()
                digest = replay.TRANSFER_DIGEST if runner is replay else runner.DIGEST
                report = json.loads(Path(__file__).with_name(name + ".json").read_bytes())
                builds.add(report["binarySHA256"])
                self.assertEqual(report["provider"], "apple.device")
                self.assertEqual(report["plan"]["sha256"], digest)
                self.assertEqual(report["plan"]["ids"], [s["id"] for s in sample])
                if runner is not replay:
                    self.assertEqual(report["plan"]["sessions"], len(sample))
                    self.assertEqual(report["plan"]["turns"], sum(len(s["expect"]) for s in sample))
                for module, field in ((runner, "runnerSHA256"), (evaluate, "evaluatorSHA256")):
                    content = Path(module.__file__).read_bytes()
                    self.assertEqual(report[field], hashlib.sha256(content).hexdigest())
                (attempt,) = report["attempts"]
                observations = []
                for row in attempt["cases"]:
                    if "measurement" not in row:
                        continue
                    raw = row["measurement"]
                    observation = paired.measurement(raw)
                    if runner in (independent, blind, validation):
                        # These runners keep the controller's typed tool observations.
                        for read in raw["observations"]:
                            self.assertLessEqual(
                                set(read), {"tool", "count", "subject", "needsClarification"}
                            )
                        observation["observations"] = raw["observations"]
                    observations.append(observation)
                rows = evaluate.score(sample, observations)
                self.assertEqual(attempt["cases"], rows)
                self.assertEqual(
                    attempt["complete"], len(rows) == len(observations) and attempt["exit"] == 0
                )
                summary = (
                    evaluate.summarize(rows) if runner is replay else runner.summarize(sample, rows)
                )
                self.assertEqual(attempt["summary"], summary)
        self.assertEqual(len(builds), 1)
        self.assertRegex(builds.pop(), r"^[0-9a-f]{64}$")

    def test_initial_context_build(self):
        self.verify_build(
            [
                ("transfer-context", replay),
                ("holdout-first", holdout),
                ("paired-context", paired),
            ]
        )

    def test_scoped_subject_build(self):
        self.verify_build(
            [
                ("transfer-scoped", replay),
                ("holdout-replay", holdout),
                ("paired-scoped", paired),
                ("confirmation-first", confirmation),
            ]
        )

    def test_draft_source_build(self):
        self.verify_build(
            [
                ("independent-first", independent),
                ("confirmation-draft", confirmation),
                ("transfer-draft", replay),
                ("holdout-draft", holdout),
                ("paired-draft", paired),
            ]
        )

    def test_five_pack_replay(self):
        self.verify_build(
            [
                ("independent-final", independent),
                ("confirmation-final", confirmation),
                ("transfer-final", replay),
                ("holdout-final", holdout),
                ("paired-final", paired),
            ]
        )

    def test_walkthrough_build(self):
        self.verify_build(
            [
                ("blind-first", blind),
                ("transfer-post", replay),
                ("independent-post", independent),
                ("confirmation-post", confirmation),
            ]
        )

    def test_frozen_validation_build(self):
        self.verify_build(
            [
                ("transfer-check", replay),
                ("confirmation-check", confirmation),
                ("independent-check", independent),
                ("blind-check", blind),
                ("validation-first", validation),
            ]
        )

    def test_completion_build(self):
        self.verify_build(
            [
                ("transfer-completion", replay),
                ("blind-completion", blind),
                ("validation-completion", validation),
            ]
        )
