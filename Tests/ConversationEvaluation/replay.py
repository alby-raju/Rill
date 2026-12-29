"""Run the held-out transfer set or replay earlier missed reviews and withdrawals."""

import argparse
import hashlib
import json
import os
import platform
from datetime import datetime, timezone
from pathlib import Path

import evaluate
import paired

TRANSFER_DIGEST = "10df6b6f272843a582a5a3aebd83138027591e2f55aea337f4ff852cebbf57b3"


def transfer():
    raw = Path(__file__).with_name("transfer-v1.jsonl").read_bytes()
    if hashlib.sha256(raw).hexdigest() != TRANSFER_DIGEST:
        raise ValueError("Changed transfer stimuli")
    rows = [json.loads(line) for line in raw.splitlines()]
    used = {
        paired.normalized(m)
        for case in evaluate.cases("all") + paired.cases()
        for m in case["messages"]
    }
    families = {}
    for index, row in enumerate(rows, 1):
        if row["id"] != f"S{index:03}" or row["scene"] not in {
            "home",
            "collection",
            "request",
            "evidence",
        }:
            raise ValueError("Unrecognized ID or scene")
        if not 1 <= len(row["messages"]) == len(row["expect"]) <= 4:
            raise ValueError("Each turn needs an expected outcome")
        for message in row["messages"]:
            key = paired.normalized(message)
            if not key or key in used or len(message.encode()) > 512:
                raise ValueError("Missing, oversized or repeated message")
            used.add(key)
        families.setdefault(row["family"], []).append(row)
    if len(families) != 8:
        raise ValueError("Unexpected transfer sample")
    for group in families.values():
        if sorted(row["style"] for row in group) != ["casual", "limited", "standard"]:
            raise ValueError("Incomplete wording comparison")
        if len({(row["scene"], tuple(row["expect"])) for row in group}) != 1:
            raise ValueError("Unmatched starting state or goal")
    return sorted(rows, key=evaluate.rank)


def sample():
    selected = set()
    for cohort in ("pilot", "reserve"):
        path = Path(__file__).with_name(f"{cohort}-first.json")
        source = json.loads(path.read_text(encoding="utf-8"))
        if source["plan"]["sha256"] != evaluate.DIGEST:
            raise ValueError("Expected the original evaluation pack")
        for row in source["attempts"][0]["cases"]:
            measurement = row["measurement"]
            if row["grade"] != "match" and (
                measurement["trafficReview"]
                or measurement["changeReview"]
                or row["family"] == "withdrawal"
            ):
                selected.add(row["id"])
    return [case for case in evaluate.cases("all") if case["id"] in selected]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--cohort", choices=("reviews", "transfer"), default="reviews")
    args = parser.parse_args()
    app = args.app.resolve(strict=True)
    if platform.system() != "Darwin" or not app.is_file() or not os.access(app, os.X_OK):
        parser.error("Requires an executable DEBUG build on macOS")
    code = app.read_bytes()
    if evaluate.MARKER not in code or b"RILL_EVALUATION_OK" not in code:
        parser.error("Missing the isolated conversation evaluation markers")
    held_out = args.cohort == "transfer"
    sessions = transfer() if held_out else sample()
    report = {
        "plan": {
            "cohort": "transfer" if held_out else "previously-missed-reviews",
            "sha256": TRANSFER_DIGEST if held_out else evaluate.DIGEST,
            "ids": [s["id"] for s in sessions],
        },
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
        result = evaluate.run(app, sessions)
        for row in result["cases"]:
            if "measurement" in row:
                row["measurement"] = paired.measurement(row["measurement"])
        report["attempts"] = [result]
        report["finished"] = datetime.now(timezone.utc).isoformat()
        json.dump(report, output, separators=(",", ":"))
        output.write("\n")
    print(json.dumps(result["summary"], sort_keys=True))
    if not result["complete"]:
        raise SystemExit("Incomplete run recorded. Preserve this report.")


if __name__ == "__main__":
    main()
