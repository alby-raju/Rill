"""Measure method edits and run reviews. Only --loopback can approve a fixture request."""

import argparse
import hashlib
import json
import os
import platform
from datetime import datetime, timezone
from pathlib import Path

import evaluate
import session_language as study

PACKS = {
    "get-run": "564d947cb21fafe4ffc48bb6301b4ef19b17dad2e4463a828703cce1090ffa70",
    "get-check": "4121862d05873b41529f6da323e4a49de97b1eb2ba0c5e271b686b741ee3d530",
    "verb-intent": "ba478b60b98a01cc58a2bb702c8066d750c5646947e71c0ad8795d835580cad3",
    "methods": "8c2aeb29f7f392c18947ae066f191ee523a2824b549b6394ad44399b3e73ef60",
    "edit-audit": "8997b29454e5cf13954ba81372e3a2a0474886bbc0cfa94b20dbcca7dcf168de",
    "edit-confirm": "2ecb9aa023e1263c75156dda64b9a24bbe6ad23d7ce8e4e2dd64ff7f4aaad5f9",
}
GET_COHORTS = {"get-run": "G", "get-check": "C"}


def cases(cohort):
    target = Path(__file__).with_name(f"session-{cohort}-v1.jsonl")
    raw = target.read_bytes()
    if hashlib.sha256(raw).hexdigest() != PACKS[cohort]:
        raise ValueError("Changed method pack")
    seen = {
        study.normalized(message)
        for pack in target.parent.glob("*-v1.jsonl")
        if pack != target
        for line in pack.read_bytes().splitlines()
        for message in json.loads(line)["messages"]
    }
    sample = [json.loads(line) for line in raw.splitlines()]
    if cohort in GET_COHORTS:
        count, prefix = 10, GET_COHORTS[cohort]
    else:
        count, prefix = (20, "V") if cohort == "verb-intent" else (30, "M")
    if len(sample) != count:
        raise ValueError("Invalid method cohort")
    for i, item in enumerate(sample):
        if cohort == "verb-intent" or cohort in GET_COHORTS:
            family = "change" if cohort == "verb-intent" and i < 10 else "run"
            if item["family"] != family:
                raise ValueError("Invalid intent group")
            goal = "method.r0.PUT" if family == "change" else "run.r0.1.1"
        else:
            family = ("PUT", "PATCH", "POST")[i // 10]
            if item["method"] != family:
                raise ValueError("Invalid method group")
            goal = f"method.r0.{family}"
        (message,) = item["messages"]
        key = study.normalized(message)
        if (
            item["id"] != f"{prefix}{i + 1:03}"
            or not key
            or key in seen
            or len(message.encode()) > 512
            or item["style"] not in study.STYLES
        ):
            raise ValueError("Invalid or repeated method prompt")
        seen.add(key)
        item.update(scene="request", family=family, expect=[goal])
    return sample


def loopback_cases(cohort):
    if cohort not in GET_COHORTS:
        raise ValueError("Expected a single-GET cohort")
    return [
        dict(item, scene="protectedRequest", family="admin", expect=["admin"])
        for item in cases(cohort)
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--cohort", choices=tuple(PACKS), required=True)
    parser.add_argument(
        "--loopback", action="store_true", help="Approve a single protected GET per case"
    )
    parser.add_argument("--app", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    if args.loopback and args.cohort not in GET_COHORTS:
        parser.error("--loopback requires --cohort get-run or get-check")
    sample = loopback_cases(args.cohort) if args.loopback else cases(args.cohort)
    plan = {
        "cohort": f"session-{args.cohort}",
        "pack": f"session-{args.cohort}-v1.jsonl",
        "sha256": PACKS[args.cohort],
        "sessions": len(sample),
        "turns": sum(len(item["messages"]) for item in sample),
        "ids": [item["id"] for item in sample],
    }
    if args.loopback:
        plan["loopback"] = True
    if args.check:
        print(json.dumps(plan, sort_keys=True))
        return
    if not args.app or not args.out:
        parser.error("Supply --check or both --app and --out")
    app = args.app.resolve()
    if not app.is_file() or not os.access(app, os.X_OK):
        parser.error("--app must point to an executable")
    binary = app.read_bytes()
    evaluator = study if args.loopback else evaluate
    markers = (
        (study.STATE.encode(), study.MARKER, study.DONE, b"protectedRequest")
        if args.loopback
        else (evaluate.MARKER, b"RILL_EVALUATION_OK")
    )
    if b"--ui-evaluation" not in binary or not all(marker in binary for marker in markers):
        parser.error("Missing the isolated conversation evaluation markers")
    if args.out.exists():
        parser.error("Choose a new output path")
    report = {
        "plan": plan,
        "binarySHA256": hashlib.sha256(binary).hexdigest(),
        "runnerSHA256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "evaluatorSHA256": hashlib.sha256(Path(evaluator.__file__).read_bytes()).hexdigest(),
        "provider": "apple.device",
        "model": "system default",
        "locale": "en",
        "os": platform.mac_ver()[0],
        "arch": platform.machine(),
        "started": datetime.now(timezone.utc).isoformat(),
    }
    with args.out.open("x", encoding="utf-8") as output:
        attempt = evaluator.run(app, sample)
        report["attempts"] = [attempt]
        report["finished"] = datetime.now(timezone.utc).isoformat()
        json.dump(report, output, indent=2)
        output.write("\n")
    print(json.dumps(attempt["summary"], sort_keys=True))
    if not attempt["complete"]:
        raise SystemExit("Incomplete run recorded. Preserve this report.")


if __name__ == "__main__":
    main()
