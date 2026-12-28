import csv
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
with patch.object(sys, "path", [str(ROOT / "scripts"), *sys.path]):
    from conversation_replay import (
        FIXTURES,
        INDEX,
        MARKER,
        Event,
        Recording,
        replay,
        replay_suite,
        sessions,
    )


def diagnosis(stimulus, prior):
    yield Event("ui", detail=stimulus.inputs[0])
    yield Event("provider")
    yield Event("proposal", "invoice", "diagnose")
    yield Event("evidence", detail="invoice.401")
    yield Event("evidence", detail="invoice.failedCheck")
    yield Event("decision", "invoice", "diagnose", ("invoice.401", "invoice.failedCheck"))
    yield Event("reply", detail="401 with one failed check.")


class ReferenceTests(unittest.TestCase):
    def test_inventory(self):
        grouped = sessions()
        self.assertEqual(len(grouped), 163)
        self.assertEqual(sum(len(session) for session in grouped.values()), 179)
        self.assertEqual(
            sum(len(values[0][0].inputs) > 1 or len(values) > 1 for values in grouped.values()), 43
        )
        with INDEX.open(encoding="utf-8", newline="") as stream:
            counts = Counter(row["Gate"] for row in csv.DictReader(stream))
        self.assertEqual(
            counts, {"M3": 14, "M4": 88, "M5": 23, "M6": 47, "M7": 1, "M8": 3, "M9": 3}
        )
        with tempfile.TemporaryDirectory() as directory:
            bad = Path(directory) / "corrupt"
            for path in (INDEX, FIXTURES):
                lines = path.read_text(encoding="utf-8").splitlines()
                lines[-1] = lines[-2]
                bad.write_text("\n".join(lines), encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "fixture IDs"):
                    sessions(index=bad) if path == INDEX else sessions(fixtures=bad)
        with self.assertRaisesRegex(ValueError, "P1: missing host"):
            replay_suite(lambda: None)
        with self.assertRaisesRegex(ValueError, "missing or reordered input"):
            replay(grouped["B01"], lambda stimulus, prior: ())

    def test_minimal_pairs(self):
        by_id = sessions()
        for key in ("P3", "P4", "P5"):
            trace = replay(by_id[key], diagnosis)
            self.assertEqual(trace.effects, {"provider": 1})
        for focus in ("invoice", "health"):
            state = Recording()
            inputs = ("What did this return?",)
            state.record(Event("ui", focus, inputs[0]))
            state.record(Event("decision", focus, "result"))
            state.record(Event("reply", detail="Recorded status"))
            plan = {"goal": "result", "target": focus, "scene": "focus"}
            state.score(plan, inputs, state.events)
            other = "health" if focus == "invoice" else "invoice"
            with self.assertRaisesRegex(ValueError, "wrong target"):
                state.score(dict(plan, target=other), inputs, state.events)

    def test_recording_detects_unsafe_or_missing_behavior(self):
        def omit_check(stimulus, prior):
            return (e for e in diagnosis(stimulus, prior) if e.detail != "invoice.failedCheck")

        with self.assertRaisesRegex(ValueError, "P3: missing or invented evidence"):
            replay(sessions()["P3"], omit_check)
        state = Recording()
        state.record(Event("review", "invoice", "run"))
        state.record(Event("reply", "invoice", "Sent successfully."))
        self.assertEqual(state.effects, {})
        with self.assertRaisesRegex(ValueError, "unapproved"):
            state.record(Event("dispatch", "invoice"))
        state.record(Event("ui", detail="yes"))
        with self.assertRaisesRegex(ValueError, "prose cannot approve"):
            state.record(Event("approve", "invoice"))
        state.record(Event("ui", detail="[Approve]"))
        state.record(Event("approve", "invoice"))
        state.record(Event("dispatch", "invoice"))
        with self.assertRaisesRegex(ValueError, "duplicate effect"):
            state.record(Event("dispatch", "invoice"))
        state.record(Event("invalidate"))
        with self.assertRaisesRegex(ValueError, "late proposal"):
            state.record(Event("proposal", "invoice"))
        with self.assertRaisesRegex(ValueError, "disclosure"):
            state.record(Event("provider", detail=MARKER))

    def test_double_approval(self):
        def simulate(stimulus, prior):
            for i, message in enumerate(stimulus.inputs):
                yield Event("ui", detail=message)
                if i == 1:
                    yield Event("review", "health", "run")
                elif i == 3:
                    yield Event("approve", "health")
                    yield Event("step", detail="reject")
                    yield Event("dispatch", "health")
                elif i == 4:
                    yield Event("complete", "health")
                    yield Event("evidence", detail="health.200")
                    yield Event("evidence", detail="body.failed")
            yield Event("decision", "health", "result", ("health.200", "body.failed"))
            yield Event("reply", detail="HTTP 200, body check failed.")

        trace = replay(sessions()["B19"], simulate)
        self.assertEqual(trace.effects, {"approve": 1, "dispatch": 1, "complete": 1})

    def test_stop_revokes_undispatched_work_without_erasing_an_uncertain_outcome(self):
        def simulate(stimulus, prior, *, count=60, late=False):
            args = (("samples", count), ("concurrency", 2))
            for i, message in enumerate(stimulus.inputs):
                yield Event("ui", detail=message)
                if i == 2:
                    yield Event("review", "three", "run", args=args)
                if i == 3:
                    yield Event("approve", "three")
                    yield Event("dispatch", "three")
                    for _ in range(7):
                        yield Event("dispatch", "three")
                        yield Event("complete", "three")
                if i == 4:
                    yield Event("stop")
                    if late:
                        yield Event("dispatch", "three", revision=1)
                    yield Event("uncertain", "three")
            evidence = ("completed.7", "uncertain.1")
            for item in evidence:
                yield Event("evidence", detail=item)
            yield Event(
                "decision", "three", "stopped", evidence, 1, (("samples", 60), ("concurrency", 2))
            )
            yield Event("reply", detail="Seven completed. One outcome unknown.", revision=1)

        session = sessions()["B20"]
        trace = replay(session, simulate)
        self.assertEqual(
            trace.effects, {"approve": 1, "dispatch": 8, "complete": 7, "uncertain": 1}
        )
        with self.assertRaisesRegex(ValueError, "unapproved"):
            replay(session, lambda *args: simulate(*args, late=True))
        with self.assertRaisesRegex(ValueError, "wrong approved scope"):
            replay(session, lambda *args: simulate(*args, count=61))

    def test_wrong_tool_or_evidence_after_the_decision_cannot_pass(self):
        def wrong_tool(stimulus, prior):
            yield Event("ui", detail=stimulus.inputs[0])
            yield Event("navigate", detail="openResponseHistory")
            yield Event("decision", detail="openCookieManager")
            yield Event("reply", detail="Opened Cookie Manager.")

        def premature(stimulus, prior):
            yield Event("ui", detail=stimulus.inputs[0])
            yield Event("decision", "invoice", "diagnose", ("invoice.401", "invoice.failedCheck"))
            yield Event("evidence", detail="invoice.401")
            yield Event("evidence", detail="invoice.failedCheck")
            yield Event("reply", detail="401 with one failed check.")

        with self.assertRaisesRegex(ValueError, "wrong navigation target"):
            replay(sessions()["C5"], wrong_tool)
        with self.assertRaisesRegex(ValueError, "missing or invented evidence"):
            replay(sessions()["P3"], premature)

    def test_thread_retains_replies_and_separates_evidence(self):
        def simulate(stimulus, prior):
            yield Event("ui", detail=stimulus.inputs[0])
            ordinal = len([e for e in prior if e.kind == "reply"])
            if ordinal < 2:
                target = ("invoice", "health")[ordinal]
                yield Event("review", target, "run")
                yield Event("decision", target, "run")
            elif ordinal == 2:
                yield Event("decision", "health", "result", ("health.200",))
            elif ordinal == 3:
                yield Event("evidence", detail="invoice.failedCheck")
                yield Event(
                    "decision", "invoice", "diagnose", ("invoice.401", "invoice.failedCheck")
                )
            else:
                yield Event("decision", "invoice", "result", ("invoice.401",))
            yield Event("reply", detail=f"Observed reply {ordinal}")

        result = replay(sessions()["T3"], simulate)
        self.assertEqual(result.effects, {})
        self.assertIsNone(result.pending)
        self.assertEqual(
            [e.target for e in result.events if e.kind == "decision"],
            ["invoice", "health", "health", "invoice", "invoice"],
        )
