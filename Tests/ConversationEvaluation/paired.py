"""Paired wording study using the frozen English evaluator and isolated DEBUG preview."""

import argparse
import hashlib
import json
import os
import platform
import re
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path

import evaluate

PACK = Path(__file__).with_name("paired-v1.jsonl")
DIGEST = "6906b5c2a0896e31e97dda9041c3024f604b9513e019c9761b6a5a9f68f3bc91"
STYLES = ("complete", "conversational", "shorthand", "fragmentary")


def normalized(message):
    return " ".join(message.casefold().split()).strip(" .?!")


def cases():
    raw = PACK.read_bytes()
    if hashlib.sha256(raw).hexdigest() != DIGEST:
        raise ValueError("Paired pack digest mismatch")
    used = {normalized(m) for r in evaluate.cases("all") for m in r["messages"]}
    sample = [json.loads(line) for line in raw.splitlines()]
    groups = defaultdict(list)
    for index, row in enumerate(sample, 1):
        if row["id"] != f"F{index:03}" or row["scene"] not in {
            "request",
            "collection",
            "home",
            "evidence",
        }:
            raise ValueError("Invalid paired ID or scene")
        if not 1 <= len(row["messages"]) == len(row["expect"]) <= 4:
            raise ValueError("Unpaired turn")
        for message in row["messages"]:
            key = normalized(message)
            if not key or key in used or len(message.encode()) > 512:
                raise ValueError(f"Empty, repeated or oversized input in {row['id']}")
            used.add(key)
        if any(
            not goal or goal == "answer" or "+" in goal or "/" in goal for goal in row["expect"]
        ):
            raise ValueError("Every turn needs one strict goal")
        groups[row["family"]].append(row)
    if len(groups) != 9:
        raise ValueError("Unexpected task count")
    for group in groups.values():
        if Counter(r["style"] for r in group) != Counter(STYLES):
            raise ValueError("Each task needs one session per style")
        if len({(r["scene"], tuple(r["expect"])) for r in group}) != 1:
            raise ValueError("The same task must use the same scene and goals in every style")
    return sorted(sample, key=evaluate.rank)


def summarize(sample, results):
    summary = evaluate.summarize(results)
    by_id = {r["id"]: r["style"] for r in sample}
    summary["byStyle"] = {
        style: evaluate.summarize([r for r in results if by_id[r["id"]] == style])["sessions"]
        for style in STYLES
    }
    # Incomplete groups stay in the denominator, even if one observed style already missed.
    groups = summary["families"].values()
    summary["allFourStyles"] = dict(
        Counter(
            "unobserved"
            if group.get("unobserved")
            else "match"
            if group.get("match") == 4
            else "miss"
            for group in groups
        )
    )
    return summary


def measurement(row):
    """Keep only host categories and scalar evidence needed to replay strict scoring."""
    fields = ("session", "turn", "calls", "bytes", "milliseconds", "remaining")
    flags = ("trafficReview", "changeReview")
    if any(type(row[k]) is not int or row[k] < 0 for k in fields) or any(
        type(row[k]) is not bool for k in flags
    ):
        raise ValueError("Invalid scalar measurement")
    if (
        row["phase"]
        not in {
            "Privacy check",
            "Context",
            "Provider",
            "Local lookup",
            "Response validation",
            "Local action",
            "Reply ready",
        }
        or not re.fullmatch(r"[A-Za-z0-9_.-]{1,96}", row["outcome"])
        or not re.fullmatch(r"[A-Za-z]{0,32}", row["failure"])
    ):
        raise ValueError("Invalid host category")
    return {k: row[k] for k in (*fields, *flags, "outcome", "phase", "failure")}


def attempt(app, sample):
    observed = evaluate.run(app, sample)
    rows = [measurement(r["measurement"]) for r in observed["cases"] if "measurement" in r]
    scored = evaluate.score(sample, rows)
    return {
        "exit": observed["exit"],
        "complete": observed["complete"],
        "summary": summarize(sample, scored),
        "cases": scored,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Validate both packs offline")
    parser.add_argument("--app", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    sample = cases()
    plan = {
        "cohort": "paired",
        "pack": PACK.name,
        "sha256": DIGEST,
        "sessions": len(sample),
        "turns": sum(len(r["messages"]) for r in sample),
        "ids": [r["id"] for r in sample],
    }
    if args.check:
        print(json.dumps(plan, sort_keys=True))
        return
    if not args.app or not args.out:
        parser.error("Expected --app <debug executable> --out <new report file>")
    app = args.app.resolve(strict=True)
    if platform.system() != "Darwin" or not app.is_file() or not os.access(app, os.X_OK):
        parser.error("Requires an executable DEBUG build on macOS")
    code = app.read_bytes()
    if evaluate.MARKER not in code or b"RILL_EVALUATION_OK" not in code:
        parser.error("Missing the isolated conversation evaluation markers")
    report = {
        "plan": plan,
        "binarySHA256": hashlib.sha256(code).hexdigest(),
        "runnerSHA256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "evaluatorSHA256": hashlib.sha256(Path(evaluate.__file__).read_bytes()).hexdigest(),
        "os": platform.mac_ver()[0],
        "arch": platform.machine(),
        "provider": "apple.device",
        "model": "system default",
        "locale": "en",
        "started": datetime.now(timezone.utc).isoformat(),
    }
    with args.out.open("x", encoding="utf-8") as output:
        result = attempt(app, sample)
        report["attempts"] = [result]
        report["finished"] = datetime.now(timezone.utc).isoformat()
        json.dump(report, output, separators=(",", ":"))
        output.write("\n")
    print(json.dumps(result["summary"], sort_keys=True))
    if not result["complete"]:
        raise SystemExit("Incomplete run recorded. Preserve this report.")


if __name__ == "__main__":
    main()
