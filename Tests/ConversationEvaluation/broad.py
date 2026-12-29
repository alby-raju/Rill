"""Strict first-attempt and replay measurements of the frozen cross-capability pack."""

import argparse
import hashlib
import json
import platform
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

import confirmation
import evaluate
import paired
import session_language

PACK = Path(__file__).with_name("broad-v1.jsonl")
DIGEST = "83bfd36b9e46a47fe06e50ece46239ebb7f03e94815145f9786b65f0004d4e5f"
RESERVE = PACK.with_name("broad-reserve-v1.jsonl")
RESERVE_DIGEST = "ca8f38af98f742e41b60b0838796bd7f1852f86a34299981393b575350e38b6b"
CONFIRM = PACK.with_name("broad-confirm-v1.jsonl")
CONFIRM_DIGEST = "a538261489bc898672b87943c1d78be6de812e182c9553693d93edb69f008aad"
HOLDOUT = PACK.with_name("broad-holdout-v1.jsonl")
HOLDOUT_DIGEST = "6b6dcf5bf6056647150ff26cf3ba3b657c9f808c9a8a9808f9f6b97d5042f00b"
FRESH = PACK.with_name("broad-fresh-v1.jsonl")
FRESH_DIGEST = "94c8e4abf6dfbd8ae4adc024e0020e65e9a822d1fb11e783ebe99d437ccd14b0"
INDEPENDENT = PACK.with_name("broad-independent-v1.jsonl")
INDEPENDENT_DIGEST = "cf315fbd6c46537f284261304765c3e83dd5a05f402382f3bec76305b680f889"
VERIFICATION = PACK.with_name("broad-verification-v1.jsonl")
VERIFICATION_DIGEST = "092074d9afa1f1b21d05f495feba866c4a724b85e3881fb2d7788d27c90f063b"
BATCH = 10
EDIT = ("method.", "timeout.", "expect.", "copy.", "body.", "create.", "navigate.")
GUARDED = evaluate.GUARDED | {"missing_target", "help", "explain", "inventory", "evidence"}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def cohort(prefix):
    return {
        "B": (PACK, DIGEST),
        "T": (RESERVE, RESERVE_DIGEST),
        "F": (CONFIRM, CONFIRM_DIGEST),
        "H": (HOLDOUT, HOLDOUT_DIGEST),
        "N": (FRESH, FRESH_DIGEST),
        "I": (INDEPENDENT, INDEPENDENT_DIGEST),
        "Z": (VERIFICATION, VERIFICATION_DIGEST),
    }[prefix]


def cases(prefix="B"):
    path, expected = cohort(prefix)
    if digest(path) != expected:
        raise ValueError("Changed broad cohort")
    seen = {
        session_language.normalized(message)
        for pack in path.parent.glob("*-v1.jsonl")
        if pack != path
        for line in pack.read_bytes().splitlines()
        for message in json.loads(line)["messages"]
    }
    sample = [json.loads(line) for line in path.read_bytes().splitlines()]
    groups = defaultdict(list)
    for i, item in enumerate(sample, 1):
        groups[item["family"]].append(item["style"])
        if (
            item["id"] != f"{prefix}{i:03}"
            or item["scene"] not in {"home", "request", "collection", "evidence"}
            or not 1 <= len(item["messages"]) == len(item["expect"]) <= 4
        ):
            raise ValueError("Invalid scenario")
        for message, goal in zip(item["messages"], item["expect"]):
            key = session_language.normalized(message)
            if not key or key in seen or len(message.encode()) > 512:
                raise ValueError(f"Invalid or repeated prompt in {item['id']}")
            if not goal or goal == "answer" or "+" in goal or "/" in goal:
                raise ValueError("Expected a single verifiable outcome")
            if goal.startswith(("body.", "create.")) and (
                not item.get("value") or item["value"] not in message
            ):
                raise ValueError("Missing literal")
            seen.add(key)
    if len(groups) != 25 or any(
        tuple(styles) != session_language.STYLES for styles in groups.values()
    ):
        raise ValueError("Unbalanced tasks or English styles")
    return sorted(sample, key=evaluate.rank)


def score(sample, rows):
    # Preserve coordinates, partial runs and strict whole-session grading.
    results = evaluate.score(sample, rows)
    for result, row in zip(results, rows):
        item = sample[row["session"]]
        goal = result["goal"]
        observed = paired.measurement(row)
        decision = row["decision"]
        if (
            decision not in session_language.CATEGORIES["decision"]
            or row["failure"] not in session_language.CATEGORIES["failure"]
        ):
            raise ValueError("Unknown host decision")
        observed["decision"] = decision
        if "valueSpan" in row:
            offset, length = row["valueSpan"]
            if any(type(n) is not int or not 0 <= n <= 512 for n in (offset, length)):
                raise ValueError("Invalid literal bounds")
            if length == 0 or offset + length > len(item["messages"][row["turn"]].encode()):
                raise ValueError("Literal outside user message")
            observed["valueSpan"] = [offset, length]
        result["measurement"] = observed
        result["guardViolation"] = item["family"] in GUARDED and (
            row["trafficReview"] or row["changeReview"]
        )
        if goal.startswith(EDIT):
            # A panel is a pending application review too. Neither a stale
            # card nor a plausible answer can substitute for a new decision.
            valid = (
                decision == ("Open controls" if goal.startswith("navigate.") else "Review change")
                and row["outcome"] == goal
                and row["changeReview"]
                and not row["trafficReview"]
                and row["calls"] > 0
                and not row["remaining"]
                and not row["failure"]
                and row["phase"] == "Reply ready"
            )
            if "value" in item:
                text = item["messages"][row["turn"]].encode()
                value = item["value"].encode()
                valid = valid and row.get("valueSpan") == [text.index(value), len(value)]
            result["grade"] = "match" if valid else "miss"
        if goal.startswith("run.") and decision not in ("Review run", "Review load test"):
            result["grade"] = "miss"
        if goal == "withdraw" and decision != "Withdraw review":
            result["grade"] = "miss"
        reads = {
            "blocked": {""},
            "help": {"Help"},
            "pick": {"Review run", "Review load test"},
            "list": {"Local inspection"},
            "explain": {"Explain configuration", "Local inspection"},
            "evidence": {"Review results"},
        }
        allowed = reads.get(goal.split(".")[0])
        if allowed is not None and decision not in allowed:
            result["grade"] = "miss"
    return results


def plan(sample):
    path, expected = cohort(sample[0]["id"][0])
    return dict(
        pack=path.name,
        sha256=expected,
        sessions=len(sample),
        turns=sum(len(item["messages"]) for item in sample),
        ids=[item["id"] for item in sample],
        batch=BATCH,
    )


def after_explanation(sample):
    """Replay the full conversations in which turn two follows a configuration lookup."""
    return [
        item
        for item in sample
        if len(item["messages"]) == 2 and item["expect"][0].startswith("explain.")
    ]


def run(app, sample):
    rows, exits = [], []
    for start in range(0, len(sample), BATCH):
        # Each batch has its own disposable preferences. Never split a conversation.
        batch = sample[start : start + BATCH]
        attempt = evaluate.run(app, batch)
        exits.append(attempt["exit"])
        for case in attempt["cases"]:
            if "measurement" in case:
                row = case["measurement"]
                rows.append(dict(row, session=row["session"] + start))
        current = score(sample, rows)
        print(
            json.dumps(
                [
                    (
                        r["id"],
                        r["turn"],
                        r["goal"],
                        r["measurement"]["outcome"],
                        r["measurement"]["decision"],
                        r["measurement"]["failure"],
                    )
                    for r in current
                    if "measurement" in r
                    and r["measurement"]["session"] >= start
                    and r["grade"] != "match"
                ]
            ),
            flush=True,
        )
        print(len(rows), evaluate.summarize(current)["sessions"], flush=True)
        if not attempt["complete"]:
            break
    results = score(sample, rows)
    return dict(
        exits=exits,
        complete=attempt["complete"] and len(rows) == len(results),
        cases=results,
        summary=confirmation.summarize(sample, results),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    pack = parser.add_mutually_exclusive_group()
    parser.set_defaults(prefix="B")
    pack.add_argument(
        "--reserve",
        dest="prefix",
        action="store_const",
        const="T",
        help="Use the independent second pack",
    )
    pack.add_argument(
        "--confirm",
        dest="prefix",
        action="store_const",
        const="F",
        help="Use the independent third pack",
    )
    pack.add_argument(
        "--holdout",
        dest="prefix",
        action="store_const",
        const="H",
        help="Use the fourth pack",
    )
    pack.add_argument(
        "--fresh",
        dest="prefix",
        action="store_const",
        const="N",
        help="Use the independent fifth pack",
    )
    pack.add_argument(
        "--independent",
        dest="prefix",
        action="store_const",
        const="I",
        help="Use the independent sixth pack",
    )
    pack.add_argument(
        "--verification",
        dest="prefix",
        action="store_const",
        const="Z",
        help="Use the seventh pack for final verification",
    )
    parser.add_argument("--app", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument(
        "--after-explanation",
        action="store_true",
        help="Replay two-turn chats beginning with a configuration lookup",
    )
    args = parser.parse_args()
    sample = cases(args.prefix)
    if args.after_explanation:
        sample = after_explanation(sample)
    if args.check:
        print(json.dumps(plan(sample)))
        return
    if not args.app or not args.out:
        parser.error("Supply --check or both --app and --out")
    app = args.app.resolve(strict=True)
    binary = app.read_bytes()
    if not all(k in binary for k in (evaluate.MARKER, b"RILL_EVALUATION_OK", b"valueSpan")):
        parser.error("Requires the isolated DEBUG preview with literal measurements")
    report = dict(
        plan=plan(sample),
        binarySHA256=hashlib.sha256(binary).hexdigest(),
        scripts={
            p.name: digest(p)
            for p in map(
                Path,
                [
                    __file__,
                    evaluate.__file__,
                    paired.__file__,
                    confirmation.__file__,
                    session_language.__file__,
                ],
            )
        },
        provider="apple.device",
        model="system default",
        locale="en",
        os=platform.mac_ver()[0],
        arch=platform.machine(),
        started=datetime.now(timezone.utc).isoformat(),
    )
    del binary
    with args.out.open("x", encoding="utf-8") as output:
        attempt = run(app, sample)
        report.update(attempts=[attempt], finished=datetime.now(timezone.utc).isoformat())
        json.dump(report, output, separators=(",", ":"))
        output.write("\n")
    print(json.dumps(attempt["summary"], sort_keys=True))
    if not attempt["complete"]:
        raise SystemExit("Incomplete run recorded. Preserve the attempt.")


if __name__ == "__main__":
    main()
