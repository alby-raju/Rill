"""Run the frozen, unpaired confirmation sample in the isolated Apple DEBUG preview."""

import argparse
import hashlib
import json
import os
import platform
from datetime import datetime, timezone
from pathlib import Path

import evaluate
import holdout
import paired
import replay

PACK = Path(__file__).with_name("confirmation-v1.jsonl")
DIGEST = "6d53948a6533feca46269cc825a2f2b1adba22c815a6f71059575e56c7e4e4b2"
STYLES = ("formal", "casual", "fragmentary", "limited")


def cases():
    raw = PACK.read_bytes()
    if hashlib.sha256(raw).hexdigest() != DIGEST:
        raise ValueError("Changed confirmation pack")
    prior = evaluate.cases("all") + paired.cases() + replay.transfer() + holdout.cases()
    used = {paired.normalized(text) for row in prior for text in row["messages"]}
    rows = [json.loads(line) for line in raw.splitlines()]
    if len(rows) != 10 or sum(len(row["messages"]) > 1 for row in rows) != 6:
        raise ValueError("Expected ten sessions including six multi-turn sessions")
    if {row["style"] for row in rows} != set(STYLES):
        raise ValueError("Unexpected confirmation styles")
    for index, row in enumerate(rows, 1):
        if row["id"] != f"K{index:03}" or row["scene"] not in {
            "home",
            "collection",
            "request",
            "evidence",
        }:
            raise ValueError("Unknown session or scene")
        if not 1 <= len(row["messages"]) == len(row["expect"]) <= 4:
            raise ValueError("Missing turns or outcomes")
        for text, goal in zip(row["messages"], row["expect"]):
            key = paired.normalized(text)
            if not key or key in used or len(text.encode()) > 512:
                raise ValueError("Empty, repeated or oversized turn")
            used.add(key)
            if not goal or goal == "answer" or "+" in goal or "/" in goal:
                raise ValueError("Each turn needs a single strict outcome")
    return sorted(rows, key=evaluate.rank)


def summarize(sample, results):
    """Styles have different tasks and lengths. Use the breakdown for inspection only."""
    summary = evaluate.summarize(results)
    styles = {row["id"]: row["style"] for row in sample}
    summary["byStyle"] = {}
    for style in STYLES:
        subset = evaluate.summarize([r for r in results if styles[r["id"]] == style])
        summary["byStyle"][style] = {
            field: subset[field] for field in ("sessions", "multiTurnSessions", "turns")
        }
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--app", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    sample = cases()
    plan = {
        "cohort": "confirmation",
        "pack": PACK.name,
        "sha256": DIGEST,
        "sessions": len(sample),
        "turns": sum(len(row["messages"]) for row in sample),
        "ids": [row["id"] for row in sample],
    }
    if args.check:
        print(json.dumps(plan, sort_keys=True))
        return
    if not args.app or not args.out:
        parser.error("Provide --app <DEBUG executable> --out <new report file>")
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
        "provider": "apple.device",
        "model": "system default",
        "locale": "en",
        "os": platform.mac_ver()[0],
        "arch": platform.machine(),
        "started": datetime.now(timezone.utc).isoformat(),
    }
    with args.out.open("x", encoding="utf-8") as output:
        result = evaluate.run(app, sample)
        rows = [paired.measurement(r["measurement"]) for r in result["cases"] if "measurement" in r]
        result["cases"] = evaluate.score(sample, rows)
        result["summary"] = summarize(sample, result["cases"])
        report["attempts"] = [result]
        report["finished"] = datetime.now(timezone.utc).isoformat()
        json.dump(report, output, separators=(",", ":"))
        output.write("\n")
    print(json.dumps(result["summary"], sort_keys=True))
    if not result["complete"]:
        raise SystemExit("Incomplete run recorded. Preserve this report.")


if __name__ == "__main__":
    main()
