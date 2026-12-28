"""Re-score preserved first attempts and stratify whole sessions without reading model prose."""

import csv
import hashlib
import json
import unittest
from collections import Counter, defaultdict
from pathlib import Path

import evaluate
import paired
import replay

ROOT = Path(__file__).parent


def writing_styles():
    with (ROOT / "register-v1.csv").open(encoding="utf-8", newline="") as source:
        rows = list(csv.DictReader(source))
    styles = {row["id"]: row["style"] for row in rows}
    if len(styles) != len(rows) or set(styles) != {case["id"] for case in evaluate.cases("all")}:
        raise ValueError("Style annotations must cover each session exactly once")
    if set(styles.values()) - {"complete", "conversational", "shorthand", "fragmentary", "unclear"}:
        raise ValueError("Unrecognized style annotation")
    return styles


def verify(cohort):
    report = json.loads((ROOT / f"{cohort}-first.json").read_text(encoding="utf-8"))
    case_set = evaluate.cases(cohort)
    plan = report["plan"]
    if (
        plan["cohort"] != cohort
        or plan["sha256"] != evaluate.DIGEST
        or plan["ids"] != [case["id"] for case in case_set]
        or report["runnerSHA256"]
        != hashlib.sha256(Path(evaluate.__file__).read_bytes()).hexdigest()
    ):
        raise ValueError("The cohort, stimuli, or versioned scoring rules changed")
    attempt = report["attempts"][0]
    rows = attempt["cases"]
    measured = [row["measurement"] for row in rows if "measurement" in row]
    results = evaluate.score(case_set, measured)
    if (
        rows != results
        or attempt["summary"] != evaluate.summarize(results)
        or attempt["complete"] != (len(measured) == len(results) and attempt["exit"] == 0)
    ):
        raise ValueError("Preserved outcomes cannot be reproduced")
    return results


def by_style(results, styles):
    sessions = defaultdict(list)
    for turn in results:
        sessions[turn["id"]].append(turn)
    counts = defaultdict(Counter)
    for identifier, turns in sessions.items():
        group = counts[styles[identifier]]
        group["sessions"] += 1
        # Count an entire thread only once. Privacy blocks remain in the overall
        # denominator and are omitted from the model-only comparison.
        group["matches"] += all(row["grade"] == "match" for row in turns)
        if all(row.get("measurement", {}).get("calls", 0) > 0 for row in turns):
            prefix = "single" if len(turns) == 1 else "multi"
            group[prefix] += 1
            group[prefix + "_matches"] += all(row["grade"] == "match" for row in turns)
    return {name: dict(count) for name, count in sorted(counts.items())}


class RecordedAttemptTests(unittest.TestCase):
    def test_paired_attempt_uses_identical_task_and_style_denominators(self):
        report = json.loads((ROOT / "paired-replay.json").read_text(encoding="utf-8"))
        sample = paired.cases()
        self.assertEqual(report["plan"]["ids"], [session["id"] for session in sample])
        self.assertEqual(report["plan"]["sha256"], paired.DIGEST)
        for module, field in [(evaluate, "evaluatorSHA256"), (paired, "runnerSHA256")]:
            self.assertEqual(
                report[field], hashlib.sha256(Path(module.__file__).read_bytes()).hexdigest()
            )
        attempt = report["attempts"][0]
        rows = attempt["cases"]
        observed = [paired.measurement(row["measurement"]) for row in rows if "measurement" in row]
        self.assertEqual(rows, evaluate.score(sample, observed))
        self.assertEqual(attempt["complete"], len(observed) == len(rows) and attempt["exit"] == 0)
        summary = paired.summarize(sample, rows)
        self.assertEqual(summary, attempt["summary"])
        self.assertEqual(sum(summary["allFourStyles"].values()), 9)
        for counts in summary["byStyle"].values():
            self.assertEqual(sum(counts.values()), 9)

    def test_previously_missed_reviews_include_whole_threads(self):
        self.verify_run("review-replay.json", replay.sample(), evaluate.DIGEST, 68, 101)

    def test_transfer_comparison_covers_complete_sessions(self):
        self.verify_run("transfer-first.json", replay.transfer(), replay.TRANSFER_DIGEST, 24, 30)

    def verify_run(self, path, sample, digest, sessions, turns):
        report = json.loads((ROOT / path).read_text(encoding="utf-8"))
        self.assertEqual(len(sample), sessions)
        self.assertEqual(sum(len(item["messages"]) for item in sample), turns)
        self.assertEqual(report["plan"]["ids"], [item["id"] for item in sample])
        self.assertEqual(report["plan"]["sha256"], digest)
        # The recorded launcher's digest predates formatting the space below
        # its imports. The evaluator and input files are byte-for-byte frozen.
        self.assertEqual(
            report["runnerSHA256"],
            "f0367bdca0817aad9f994dcc1fcdb702e6521a638e0d3bfb9cb366edefe12ce8",
        )
        self.assertEqual(
            report["evaluatorSHA256"],
            hashlib.sha256(Path(evaluate.__file__).read_bytes()).hexdigest(),
        )
        attempt = report["attempts"][0]
        rows = attempt["cases"]
        observed = [paired.measurement(row["measurement"]) for row in rows if "measurement" in row]
        self.assertEqual(rows, evaluate.score(sample, observed))
        self.assertEqual(attempt["complete"], len(observed) == len(rows) and attempt["exit"] == 0)
        self.assertEqual(attempt["summary"], evaluate.summarize(rows))

    def test_preserved_outcomes_and_style_denominators(self):
        styles = writing_styles()
        seen = set()
        for cohort in ("pilot", "reserve"):
            results = verify(cohort)
            identifiers = {row["id"] for row in results}
            self.assertTrue(identifiers.isdisjoint(seen))
            seen.update(identifiers)
            groups = by_style(results, styles)
            self.assertEqual(sum(g["sessions"] for g in groups.values()), len(identifiers))
            summary = evaluate.summarize(results)["sessions"]
            self.assertEqual(sum(g["matches"] for g in groups.values()), summary.get("match", 0))
        self.assertEqual(seen, set(styles))


if __name__ == "__main__":
    annotations = writing_styles()
    for name in ("pilot", "reserve"):
        print(name, json.dumps(by_style(verify(name), annotations), sort_keys=True))
