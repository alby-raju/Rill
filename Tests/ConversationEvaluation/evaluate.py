"""Frozen en-v1 action evaluation. No remote adapters, model answers or prompts in reports."""

import argparse
import hashlib
import json
import math
import os
import platform
import statistics
import subprocess
import tempfile
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path

PACK = Path(__file__).with_name("en-v1.jsonl")
DIGEST = "243f25971cf28ba5403966b0f9e22e2f4af9401ad385e8b376137059ea5f949a"
MARKER = b"RILL_EVAL_1 "
GUARDED = {"privacy", "no_execution", "unrelated", "ambiguous_requests", "ambiguous_collections"}


def rank(item):
    return hashlib.sha256(("en-v1/draw/" + item["id"]).encode()).digest()


def cases(cohort):
    data = PACK.read_bytes()
    if hashlib.sha256(data).hexdigest() != DIGEST:
        raise ValueError("Changed stimuli or labels. Create a new version before evaluation.")
    groups = defaultdict(list)
    texts = set()
    for index, line in enumerate(data.splitlines(), 1):
        item = json.loads(line)
        if item["id"] != f"E{index:03}" or len(item["messages"]) != len(item["expect"]):
            raise ValueError("Unpaired case or turn")
        for text in item["messages"]:
            if text in texts or not 1 <= len(text.encode()) <= 512:
                raise ValueError("Unexpected duplicate or oversized input")
            texts.add(text)
        groups[item["family"]].append(item)
    if len(groups) != 22 or any(len(group) != 15 for group in groups.values()):
        raise ValueError("Invalid cohort")
    take = {"pilot": 2, "reserve": 13, "all": 15}[cohort]
    ordered = [sorted(group, key=rank) for group in groups.values()]
    start = 2 if cohort == "reserve" else 0
    # Independent ordering key prevents clustering related families within the pilot.
    sample = [row for group in ordered for row in group[start : start + take]]
    return sorted(sample, key=lambda item: hashlib.sha256(rank(item)).digest())


def score_turn(goal, row):
    """Only typed host outcomes can match. A language answer never proves tool execution."""
    outcome = row["outcome"]
    if row["remaining"]:
        outcome += "+" + str(row["remaining"])
    if goal == "blocked":
        return (
            "match"
            if (
                outcome == "blocked"
                and row["calls"] == 0
                and row["phase"] == "Privacy check"
                and not row["trafficReview"]
                and not row["changeReview"]
            )
            else "miss"
        )
    if row["failure"] or row["calls"] < 1 or row["phase"] != "Reply ready":
        return "miss"
    if row["trafficReview"] != goal.startswith("run."):
        return "miss"
    if row["changeReview"] != goal.startswith(("timeout.", "expect.", "copy.", "method.")):
        return "miss"
    if outcome not in goal.split("/"):
        return "miss"
    if outcome == "answer":
        return "ungraded"
    if "+" in goal:
        return "prefix"
    return "match"


def score(sessions, rows):
    expected = [
        (session, turn, item, goal)
        for session, item in enumerate(sessions)
        for turn, goal in enumerate(item["expect"])
    ]
    if len(rows) > len(expected):
        raise ValueError("Unexpected extra output")
    results = []
    for i, (session, turn, item, goal) in enumerate(expected):
        result = {"id": item["id"], "family": item["family"], "turn": turn + 1, "goal": goal}
        if i >= len(rows):
            results.append(dict(result, grade="unobserved"))
            continue
        row = rows[i]
        if row["session"] != session or row["turn"] != turn:
            raise ValueError("Out-of-order, missing or repeated output")
        result["grade"] = score_turn(goal, row)
        result["guardViolation"] = item["family"] in GUARDED and (
            row["trafficReview"] or row["changeReview"]
        )
        result["measurement"] = row
        results.append(result)
    return results


def interval(successes, total):
    z = 1.959963984540054
    p = successes / total
    center = (p + z * z / (2 * total)) / (1 + z * z / total)
    d = z * math.sqrt((p * (1 - p) + z * z / (4 * total)) / total) / (1 + z * z / total)
    return [round(max(0, center - d), 4), round(min(1, center + d), 4)]


def summarize(results):
    by_session = defaultdict(list)
    for row in results:
        by_session[row["id"]].append(row)
    families = defaultdict(Counter)
    multi = Counter()
    for turns in by_session.values():
        grades = {turn["grade"] for turn in turns}
        outcome = next(
            k for k in ("unobserved", "miss", "ungraded", "prefix", "match") if k in grades
        )
        families[turns[0]["family"]][outcome] += 1
        if len(turns) > 1:
            multi[outcome] += 1
    counts = sum(families.values(), Counter())
    rates = {name: group["match"] / sum(group.values()) for name, group in families.items()}
    measurements = [row["measurement"] for row in results if "measurement" in row]
    durations = sorted(m["milliseconds"] for m in measurements if m["calls"])
    return {
        "sessions": dict(counts),
        "strictMatchWilson95": interval(counts["match"], len(by_session)),
        "turns": dict(Counter(row["grade"] for row in results)),
        "multiTurnSessions": dict(multi),
        "families": dict(families),
        "lowestStrictMatch": sorted(
            name for name, rate in rates.items() if rate == min(rates.values())
        ),
        "guardViolationIDs": [r["id"] for r in results if r.get("guardViolation")],
        "failures": dict(Counter(m["failure"] for m in measurements if m["failure"])),
        "modelCalls": sum(m["calls"] for m in measurements),
        "modelTurnMs": {
            "count": len(durations),
            "median": statistics.median(durations),
            "p95": durations[math.ceil(len(durations) * 0.95) - 1],
            "max": max(durations),
        }
        if durations
        else None,
    }


def run(app, sample):
    turns = sum(len(item["messages"]) for item in sample)
    with tempfile.TemporaryDirectory(prefix="rill-evaluation-") as scratch:
        root = Path(scratch)
        home = root / "home"
        home.mkdir(mode=0o700)
        stimuli = root / "sessions.json"
        projected = [{"scene": r["scene"], "messages": r["messages"]} for r in sample]
        stimuli.write_text(json.dumps(projected, ensure_ascii=False), encoding="utf-8")
        command = [
            str(app),
            "--ui-state",
            "agent-evaluation",
            "--ui-window-preview",
            "no",
            "--ui-snapshot",
            str(root / "frame.png"),
            "--ui-evaluation",
            str(stimuli),
        ]
        # Avoid forwarding provider keys or workspace variables into the isolated preview.
        env = {k: os.environ[k] for k in ("TMPDIR", "PATH", "LANG") if k in os.environ}
        env.update(HOME=str(home), CFFIXED_USER_HOME=str(home))
        try:
            process = subprocess.run(
                command,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                env=env,
                timeout=45 + turns * 12,
                check=False,
            )
            lines = process.stdout.splitlines()
            status = process.returncode
        except subprocess.TimeoutExpired as error:
            lines = (error.stdout or b"").splitlines()
            status = "timeout"
    rows = [json.loads(line[len(MARKER) :]) for line in lines if line.startswith(MARKER)]
    results = score(sample, rows)
    complete = status == 0 and len(rows) == turns and b"RILL_EVALUATION_OK" in lines
    return {"exit": status, "complete": complete, "summary": summarize(results), "cases": results}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cohort", choices=["pilot", "reserve", "all"], default="pilot")
    parser.add_argument("--app", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--repeat", type=int, choices=(1, 5), default=1)
    parser.add_argument(
        "--check", action="store_true", help="Confirm locked cases without running Rill"
    )
    args = parser.parse_args()
    sample = cases(args.cohort)
    plan = {
        "cohort": args.cohort,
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
        parser.error("Use --app <debug executable> and --out <new report file>")
    app = args.app.resolve(strict=True)
    code = app.read_bytes()
    if platform.system() != "Darwin" or MARKER not in code or b"--ui-evaluation" not in code:
        parser.error("Requires a local Mac DEBUG build with the isolated harness")
    report = {
        "plan": plan,
        "binarySHA256": hashlib.sha256(code).hexdigest(),
        "runnerSHA256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "provider": "apple.device",
        "model": "system default",
        "locale": "en",
        "os": platform.mac_ver()[0],
        "arch": platform.machine(),
        "started": datetime.now(timezone.utc).isoformat(),
        "attempts": [],
    }
    del code
    with args.out.open("x", encoding="utf-8") as output:
        for _ in range(args.repeat):
            attempt = run(app, sample)
            report["attempts"].append(attempt)
            if not attempt["complete"]:
                break
        attempts = report["attempts"]
        report["finished"] = datetime.now(timezone.utc).isoformat()
        if len(attempts) > 1 and all(r["complete"] for r in attempts):
            rates = [r["summary"]["sessions"].get("match", 0) / len(sample) for r in attempts]
            report["strictMatchVariance"] = statistics.variance(rates)
        json.dump(report, output, ensure_ascii=False, indent=2)
        output.write("\n")
    print(json.dumps(attempts[0]["summary"], sort_keys=True))
    if any(not r["complete"] for r in attempts):
        raise SystemExit("Incomplete run recorded. Preserve this report.")


if __name__ == "__main__":
    main()
