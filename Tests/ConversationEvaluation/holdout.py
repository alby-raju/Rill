"""Run the frozen three-style holdout in the isolated Apple DEBUG preview."""

import argparse
import hashlib
import json
import os
import platform
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

import evaluate
import paired
import replay

PACK = Path(__file__).with_name("holdout-v1.jsonl")
DIGEST = "4717c347df570962d3d53b1018cfce5356aa5a0811cbe5ffc00da0f9de85417d"
STYLES = ("standard", "casual", "limited")


def cases():
    raw = PACK.read_bytes()
    if hashlib.sha256(raw).hexdigest() != DIGEST:
        raise ValueError("Changed holdout pack")
    used = {
        paired.normalized(m)
        for case in evaluate.cases("all") + paired.cases() + replay.transfer()
        for m in case["messages"]
    }
    rows = [json.loads(line) for line in raw.splitlines()]
    groups = defaultdict(list)
    for index, row in enumerate(rows, 1):
        if row["id"] != f"H{index:03}" or row["scene"] not in {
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
        groups[row["family"]].append(row)
    if len(groups) != 8 or sum(len(row["expect"]) > 1 for row in rows) != 12:
        raise ValueError("Expected eight tasks including four multi-turn tasks")
    for group in groups.values():
        if sorted(row["style"] for row in group) != sorted(STYLES):
            raise ValueError("Each task requires all three styles")
        if len({(row["scene"], tuple(row["expect"])) for row in group}) != 1:
            raise ValueError("Unmatched initial states or goals")
    return sorted(rows, key=evaluate.rank)


def summarize(sample, results):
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
        "cohort": "holdout",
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
