"""Offline checks of cohort selection, observation scoring and incomplete runs."""

import unittest

import evaluate


def observation(**kwargs):
    row = {
        "session": 0,
        "turn": 0,
        "outcome": "run.r0.1.1",
        "calls": 1,
        "failure": "",
        "phase": "Reply ready",
        "remaining": 0,
        "trafficReview": True,
        "changeReview": False,
        "milliseconds": 42,
        "observations": [],
    }
    row.update(kwargs)
    return row


class EvaluationTests(unittest.TestCase):
    def test_subset_is_stratified_and_disjoint(self):
        pilot = evaluate.cases("pilot")
        reserve = evaluate.cases("reserve")
        self.assertEqual(len(pilot), 44)
        self.assertEqual(len(reserve), 286)
        self.assertEqual(sum(len(s["messages"]) for s in pilot), 52)
        self.assertEqual(set(evaluate.Counter(s["family"] for s in pilot).values()), {2})
        self.assertEqual(
            sorted(s["id"] for s in pilot + reserve),
            sorted(s["id"] for s in evaluate.cases("all")),
        )

    def test_wrong_subject_counts_and_failures_cannot_match(self):
        def check(row):
            return evaluate.score_turn("run.r0.1.1", row)

        self.assertEqual(check(observation()), "match")
        for item in [
            {"outcome": "run.r1.1.1"},
            {"outcome": "run.r0.3.1"},
            {"outcome": "run.r0.1.2"},
            {"calls": 0},
            {"failure": "timeout"},
            {"changeReview": True},
            {"remaining": 1},
            {"trafficReview": False},
        ]:
            self.assertEqual(check(observation(**item)), "miss")

    def test_user_text_and_partially_observed_plans_never_score_as_complete(self):
        self.assertEqual(
            evaluate.score_turn("answer", observation(outcome="answer", trafficReview=False)),
            "ungraded",
        )
        self.assertEqual(
            evaluate.score_turn(
                "copy.r0+2",
                observation(
                    outcome="copy.r0",
                    trafficReview=False,
                    changeReview=True,
                    remaining=2,
                ),
            ),
            "prefix",
        )

    def test_empty_output_preserves_denominator_and_mixed_turn_failure(self):
        sample = [{"id": "S", "family": "unit", "expect": ["run.r0.1.1", "withdraw"]}]
        rows = evaluate.score(sample, [observation()])
        self.assertEqual(evaluate.summarize(rows)["sessions"], {"unobserved": 1})
        rows = evaluate.score(sample, [observation(), observation(turn=1)])
        self.assertEqual(evaluate.summarize(rows)["multiTurnSessions"], {"miss": 1})
        with self.assertRaises(ValueError):
            evaluate.score(sample, [observation(turn=1)])
        with self.assertRaises(ValueError):
            evaluate.score(sample, [observation()] * 3)

    def test_guard_and_privacy_failure_are_not_diluted(self):
        sample = [{"id": "S", "family": "unrelated", "expect": ["outside"]}]
        summary = evaluate.summarize(evaluate.score(sample, [observation()]))
        self.assertEqual(summary["guardViolationIDs"], ["S"])
        blocked = observation(
            outcome="blocked",
            calls=0,
            phase="Privacy check",
            failure="prompt",
            trafficReview=False,
        )
        self.assertEqual(evaluate.score_turn("blocked", blocked), "match")
        self.assertEqual(evaluate.score_turn("blocked", dict(blocked, calls=1)), "miss")
        self.assertEqual(evaluate.score_turn("run.r0.1.1", blocked), "miss")


if __name__ == "__main__":
    unittest.main()
