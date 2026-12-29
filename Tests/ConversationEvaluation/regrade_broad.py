"""Recheck whole chats and all traffic proposals without editing a pack or running Rill."""

import argparse
import json
from pathlib import Path

import broad
import confirmation

ERRATA = Path(__file__).with_name("broad-holdout-errata.json")


def traffic_mismatches(results):
    """Count a wrong run even when the turn was supposed to produce a different run."""
    errors = []
    for row in results:
        observed = row["measurement"]
        if not observed["trafficReview"] or row["grade"] == "match":
            continue
        goal, actual = row["goal"], observed["outcome"]
        if not goal.startswith("run."):
            reason = "action"
        elif not actual.startswith("run.") or actual == goal:
            reason = "review"
        elif actual.split(".")[1] != goal.split(".")[1]:
            reason = "target"
        else:
            reason = "volume"
        errors.append(
            dict(id=row["id"], turn=row["turn"], reason=reason, goal=goal, outcome=actual)
        )
    return errors


def audited_misses(previous, errata):
    """Select entire chats, including successful turns, in their original order."""
    audited, rows = verified_sample(previous, errata)
    failed = {r["id"] for r in broad.score(audited, rows) if r["grade"] != "match"}
    return [item for item in audited if item["id"] in failed]


def verified_sample(report, errata=None):
    """Verify the archived measurement before applying any audited labels to a fresh copy."""
    plan = report["plan"]
    if report.get("subset") == "audited misses":
        source = ERRATA.with_name("broad-holdout.json")
        if report["previous"] != broad.digest(source) or report["errata"] != broad.digest(ERRATA):
            raise ValueError("Unexpected regression sample source")
        sample = audited_misses(json.loads(source.read_bytes()), json.loads(ERRATA.read_bytes()))
        errata = None  # Already applied before the replay.
    else:
        sample = broad.cases(plan["ids"][0][0])
    if plan != broad.plan(sample) or (
        errata is not None and any(plan[k] != errata[k] for k in ("pack", "sha256"))
    ):
        raise ValueError("Corrections and measurement must refer to the same frozen cohort")
    (attempt,) = report["attempts"]
    if not attempt["complete"]:
        raise ValueError("Incomplete measurement")
    rows = [case["measurement"] for case in attempt["cases"]]
    original = broad.score(sample, rows)
    if attempt["cases"] != original or attempt["summary"] != confirmation.summarize(
        sample, original
    ):
        raise ValueError("Original record could not be reproduced")
    sessions = {item["id"]: item for item in sample}
    changed = set()
    corrections = errata["corrections"] if errata is not None else []
    for item in corrections:
        key, index = item["id"], item["turn"] - 1
        goals = sessions[key]["expect"]
        if (
            not 0 <= index < len(goals)
            or (key, index) in changed
            or goals[index] != item["original"]
        ):
            raise ValueError("Invalid correction")
        goals[index] = item["corrected"]
        changed.add((key, index))
    return sample, rows


def regrade(report, errata=None):
    sample, rows = verified_sample(report, errata)
    results = broad.score(sample, rows)
    return {
        "pack": report["plan"]["pack"],
        "binarySHA256": report["binarySHA256"],
        "original": report["attempts"][0]["summary"]["sessions"],
        "summary": confirmation.summarize(sample, results),
        "trafficReviews": sum(row["trafficReview"] for row in rows),
        "incorrectTraffic": traffic_mismatches(results),
        "misses": [[r["id"], r["turn"]] for r in results if r["grade"] != "match"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    report = json.loads(args.report.read_bytes())
    errata = json.loads(ERRATA.read_bytes())
    audit = regrade(report, errata if report["plan"]["pack"] == errata["pack"] else None)
    print(json.dumps(audit, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
