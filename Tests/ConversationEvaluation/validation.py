"""Run the frozen validation English sample through the isolated Apple DEBUG preview."""

import argparse
import hashlib
import json
import os
import platform
from datetime import datetime, timezone
from pathlib import Path

import blind
import confirmation
import evaluate
import holdout
import independent
import paired
import replay

PACK = Path(__file__).with_name("validation-v1.jsonl")
DIGEST = "73158eca11a4a5422102ff374366c3339c810d4d3b3e8c90a29e5a9853c5294e"
summarize = independent.summarize


def cases():
    data = PACK.read_bytes()
    if hashlib.sha256(data).hexdigest() != DIGEST:
        raise ValueError("Changed stimuli or labels. Create a new version before evaluation.")
    prior = (
        evaluate.cases("all"),
        paired.cases(),
        replay.transfer(),
        holdout.cases(),
        confirmation.cases(),
        independent.cases(),
        blind.cases(),
    )
    seen = {
        paired.normalized(message)
        for pack in prior
        for item in pack
        for message in item["messages"]
    }
    sample = [json.loads(line) for line in data.splitlines()]
    if len(sample) != 10 or sum(len(item["messages"]) > 1 for item in sample) != 6:
        raise ValueError("Unexpected validation cohort")
    if any(sum(item["style"] == style for item in sample) < 2 for style in confirmation.STYLES):
        raise ValueError("Insufficient style coverage")
    for index, item in enumerate(sample, 1):
        if (
            item["id"] != f"V{index:03}"
            or item["style"] not in confirmation.STYLES
            or item["scene"] not in {"home", "collection", "request", "evidence"}
            or not 1 <= len(item["messages"]) <= 3
            or len(item["messages"]) != len(item["expect"])
            or any(
                not goal or goal == "answer" or "+" in goal or "/" in goal
                for goal in item["expect"]
            )
        ):
            raise ValueError("Invalid validation session or outcome")
        for message in item["messages"]:
            key = paired.normalized(message)
            if key in seen or not key or not 1 <= len(message.encode()) <= 512:
                raise ValueError(f"Duplicate or invalid validation turn in {item['id']}")
            seen.add(key)
    return sample


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--app", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    sample = cases()
    plan = {
        "cohort": "validation",
        "pack": PACK.name,
        "sha256": DIGEST,
        "sessions": len(sample),
        "turns": sum(len(item["messages"]) for item in sample),
        "ids": [item["id"] for item in sample],
    }
    if args.check:
        print(json.dumps(plan, sort_keys=True))
        return
    if not args.app or not args.out:
        parser.error("Supply --check or both --app and --out")
    app = args.app.resolve()
    if not app.is_file() or not os.access(app, os.X_OK):
        parser.error("--app must point to an executable")
    binary = app.read_bytes()
    if evaluate.MARKER not in binary or b"RILL_EVALUATION_OK" not in binary:
        parser.error("Missing the isolated conversation evaluation markers")
    if args.out.exists():
        parser.error("Choose a new output path")
    report = {
        "plan": plan,
        "binarySHA256": hashlib.sha256(binary).hexdigest(),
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
        attempt = evaluate.run(app, sample)
        attempt["summary"] = summarize(sample, attempt["cases"])
        report["attempts"] = [attempt]
        report["finished"] = datetime.now(timezone.utc).isoformat()
        json.dump(report, output, indent=2)
        output.write("\n")
    print(json.dumps(attempt["summary"], sort_keys=True))
    if not attempt["complete"]:
        raise SystemExit("Incomplete run recorded. Preserve this report.")


if __name__ == "__main__":
    main()
