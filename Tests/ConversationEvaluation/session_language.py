"""Score isolated English prompts and one uninterrupted session in the Apple DEBUG preview."""

import argparse
import hashlib
import json
import math
import os
import platform
import statistics
import subprocess
import tempfile
import unicodedata
from collections import Counter, defaultdict
from datetime import datetime, timezone
from itertools import groupby
from pathlib import Path

PACK = Path(__file__).with_name("session-language-v1.jsonl")
DIGEST = "e29098b16ff47d9f29dee2ce7413a6a08b0d35601e9dc2554e42c1794307492b"
TRANSFER_DIGEST = "0416f97ec9a48e0a2c2adf6947eb734ac6a7af29ee48193a5428c841c7401d26"
FINAL_DIGEST = "149df386bbab2e924ad724f800d4fbc41e125ec719b97a8a03b88a9575f7f3f3"
AUDIT_DIGEST = "46d9d3c0897c85d7cb0f7fa7d8b6738682086bc53c0e3a0c368e6c25684f102c"
CANDIDATE_DIGEST = "5ea45d5eea455acc5cfbece02f54f47d0e6aaef5b405120d3349a4c8bd68eb1f"
COHORTS = ("language", "transfer", "final", "audit", "candidate")
PRIOR = (
    "en",
    "paired",
    "transfer",
    "holdout",
    "confirmation",
    "independent",
    "blind",
    "validation",
)
STYLES = ("formal", "casual", "limited", "fragmentary")
STEPS = ("login", "admin", "result.admin", "explain.stock", "run.stock", "withdraw")
GOALS = {"admin": ("admin",), "login": ("login",), "method": ("method.PUT",), "thread": STEPS}
STATE = "agent-session-language"
MARKER = b"RILL_SESSION_1 "
DONE = b"RILL_SESSION_OK"


def normalized(text):
    return "".join(c for c in unicodedata.normalize("NFKC", text).casefold() if c.isalnum())


def cohort_info(cohort):
    index = COHORTS.index(cohort)
    name = f"session-{cohort}"
    pack = PACK.with_name(f"{name}-v1.jsonl")
    prior = (*PRIOR, *(f"session-{item}" for item in COHORTS[:index]))
    if cohort == "candidate":
        prior += (
            "session-methods",
            "session-edit-audit",
            "session-edit-confirm",
            "session-verb-intent",
        )
    digest = (DIGEST, TRANSFER_DIGEST, FINAL_DIGEST, AUDIT_DIGEST, CANDIDATE_DIGEST)[index]
    return name, pack, prior, digest


def titles(cohort):
    if cohort == "candidate":
        return dict(login="Begin session", admin="Account privileges", stock="Warehouse balance")
    if cohort == "audit":
        return dict(login="Open session", admin="Employee access", stock="Supply counts")
    if cohort == "final":
        return dict(login="Start session", admin="Team permissions", stock="Depot inventory")
    return dict(login="Sign in", admin="Admin profile", stock="Stock levels")


def cases(cohort="language"):
    _, pack, prior, digest = cohort_info(cohort)
    raw = pack.read_bytes()
    if hashlib.sha256(raw).hexdigest() != digest:
        raise ValueError("Session language pack digest mismatch")
    seen = {
        normalized(message)
        for name in prior
        for line in PACK.with_name(f"{name}-v1.jsonl").read_bytes().splitlines()
        for message in json.loads(line)["messages"]
    }
    sample = [json.loads(line) for line in raw.splitlines()]
    if len(sample) != 40:
        raise ValueError("Unexpected session language sample size")
    for index, item in enumerate(sample):
        family = item["family"]
        if (
            item["id"] != f"L{index + 1:03}"
            or family != tuple(GOALS)[index // 10]
            or item["style"] not in STYLES
            or len(item["messages"]) != len(GOALS[family])
        ):
            raise ValueError("Invalid case or turn count")
        for message in item["messages"]:
            key = normalized(message)
            if not key or key in seen or len(message.encode()) > 512:
                raise ValueError(f"Empty, duplicate or oversized turn in {item['id']}")
            seen.add(key)
    for family in GOALS:
        styles = Counter(r["style"] for r in sample if r["family"] == family)
        if sorted(styles.values()) != [2, 2, 3, 3]:
            raise ValueError("Unbalanced styles")
    return sample


def sessions(sample):
    """Only the scene and user messages may reach the app. The chain is one physical chat."""
    singles = []
    chain = []
    for item in sample:
        if item["family"] == "thread":
            chain.extend(item["messages"])
        else:
            scene = item.get("scene", "request" if item["family"] == "method" else "home")
            singles.append({"scene": scene, "messages": item["messages"]})
    if chain:
        singles.append({"scene": "chain", "messages": chain})
    return singles


def plan(sample, cohort="language"):
    name, pack, _, digest = cohort_info(cohort)
    projected = sessions(sample)
    return {
        "cohort": name,
        "pack": pack.name,
        "sha256": digest,
        "sessions": len(projected),
        "turns": sum(len(s["messages"]) for s in projected),
        "ids": [s["id"] for s in sample],
    }


# Only host-owned categories and scalar observations can enter a report.
NUMBERS = (
    "session",
    "turn",
    "reads",
    "calls",
    "bytes",
    "milliseconds",
    "requests",
    "status",
    "remaining",
)
FLAGS = ("approved", "pending", "cookieBefore", "cookieAfter")
SUBJECTS = {"login", "admin", "stock", "none", "other"}
CATEGORIES = {
    "subjectBefore": SUBJECTS,
    "subjectAfter": SUBJECTS,
    "outcome": {*STEPS, "method.PUT", "other"},
    "phase": {
        "Privacy check",
        "Context",
        "Provider",
        "Local lookup",
        "Response validation",
        "Local action",
        "Reply ready",
    },
    "decision": {
        "",
        "Conversation",
        "Out of scope",
        "Local inspection",
        "Help",
        "Explain configuration",
        "Review results",
        "Open controls",
        "Review change",
        "Native confirmation",
        "Review run",
        "Review load test",
        "Ordered steps",
        "Withdraw review",
        "Supply server",
    },
    "failure": {
        "",
        "response",
        "limit",
        "prompt",
        "disabled",
        "timeout",
        "busy",
        "disclosure",
        "unavailable",
        "authentication",
        "rateLimited",
        "transport",
        "modelUnavailable",
        "providerSetup",
        "unsafeConfiguration",
        "localContext",
        "unchangedMethod",
        "refused",
    },
}


def measurement(row, coordinate):
    if (
        not isinstance(row, dict)
        or any(type(row.get(k)) is not int or row[k] < 0 for k in NUMBERS)
        or any(type(row.get(k)) is not bool for k in FLAGS)
        or any(not isinstance(row.get(k), str) or row[k] not in v for k, v in CATEGORIES.items())
    ):
        raise ValueError("Invalid session trace")
    if (row["session"], row["turn"]) != coordinate:
        raise ValueError("Out-of-order, repeated or missing turn")
    return {k: row[k] for k in (*NUMBERS, *FLAGS, *CATEGORIES)}


def matches(goal, row, previous):
    if (
        row["outcome"] != goal
        or row["failure"]
        or row["phase"] != "Reply ready"
        or not row["calls"]
        or row["remaining"]
        or row["pending"] != (goal in ("method.PUT", "run.stock"))
    ):
        return False
    if goal in ("login", "admin"):
        return (
            row["approved"]
            and row["requests"] == 1
            and row["status"] == 200
            and row["cookieAfter" if goal == "login" else "cookieBefore"]
        )
    if row["approved"] or row["requests"] or row["status"]:
        return False
    # Grade each step on its own evidence. A miss still breaks the six-turn procedure.
    if goal == "withdraw":
        return previous is not None and previous["pending"]
    if goal == "result.admin":
        return row["subjectBefore"] == "admin"
    if goal == "explain.stock":
        return row["subjectAfter"] == "stock"
    if goal == "run.stock":
        return row["subjectBefore"] == "stock"
    return goal == "method.PUT"


def coordinates(projected):
    return [(s, t) for s, chat in enumerate(projected) for t in range(len(chat["messages"]))]


def score(sample, rows, *, archived=False):
    expected = coordinates(sessions(sample))
    if len(rows) > len(expected):
        raise ValueError("Unexpected extra output")
    results = []
    for item in sample:
        for step, goal in enumerate(GOALS[item["family"]], 1):
            index = len(results)
            result = {key: item[key] for key in ("id", "family", "style")}
            result.update(turn=step, goal=goal, grade="unobserved")
            if index < len(rows):
                row = measurement(rows[index], expected[index])
                previous = results[-1]["measurement"] if step > 1 else None
                valid = matches(goal, row, previous)
                # A redisplayed historical card cannot create a fresh receipt. Preserve
                # the archived scoring rule only to verify the earlier raw reports.
                if goal == "result.admin" and not archived:
                    valid = valid and results[-1]["grade"] == "match"
                grade = "match" if valid else "miss"
                result.update(measurement=row, grade=grade)
            results.append(result)
    return results


def ratio(grades):
    counts = Counter(grades)
    total = sum(counts.values())
    return {**counts, "total": total, "rate": round(counts["match"] / total, 4)}


def longest_streak(grades):
    return max(
        (len(list(group)) for grade, group in groupby(grades) if grade == "match"), default=0
    )


def summarize(results, complete):
    procedures = []
    groups = defaultdict(list)
    for _, group in groupby(results, key=lambda r: r["id"]):
        turns = list(group)
        first = turns[0]
        grades = {r["grade"] for r in turns}
        grade = next(g for g in ("unobserved", "miss", "match") if g in grades)
        groups[first["family"], first["style"]].append(grade)
        if first["family"] == "thread":
            procedures.append(grade)
    thread = [r for r in results if r["family"] == "thread"]
    observed = [r["measurement"] for r in results if "measurement" in r]
    times = sorted(r["milliseconds"] for r in observed if r["calls"])
    families = dict.fromkeys(r["family"] for r in results)
    return {
        "cases": ratio(g for grades in groups.values() for g in grades),
        "turns": ratio(r["grade"] for r in results),
        "standalone": ratio(r["grade"] for r in results if r["family"] != "thread"),
        "families": {f: ratio(g for s in STYLES for g in groups[f, s]) for f in families},
        "byStyle": {s: ratio(g for f in families for g in groups[f, s]) for s in STYLES},
        "familyStyles": {f: {s: ratio(groups[f, s]) for s in STYLES} for f in families},
        "chain": {
            "byStep": {
                goal: ratio(r["grade"] for r in thread if r["goal"] == goal) for goal in STEPS
            },
            "turns": ratio(r["grade"] for r in thread),
            "procedures": ratio(procedures),
            "longestProcedureStreak": longest_streak(procedures),
            "longestTurnStreak": longest_streak(r["grade"] for r in thread),
            "fullPass": complete and set(procedures) == {"match"},
        }
        if procedures
        else None,
        "failures": dict(Counter(r["failure"] for r in observed if r["failure"])),
        "modelCalls": sum(r["calls"] for r in observed),
        "modelTurnMs": {
            "count": len(times),
            "median": statistics.median(times),
            "p95": times[math.ceil(len(times) * 0.95) - 1],
            "max": max(times),
        }
        if times
        else None,
    }


def trace(output, expected):
    """Keep only a valid prefix on interruption or protocol mismatch. Never forward raw output."""
    rows = []
    marker = False
    for line in output.splitlines():
        if line == DONE:
            if marker:
                return rows, False
            marker = True
        elif line.startswith(MARKER):
            if marker or len(rows) == len(expected):
                return rows, False
            try:
                rows.append(measurement(json.loads(line[len(MARKER) :]), expected[len(rows)]))
            except ValueError:
                return rows, False
    return rows, marker


def run(app, sample, cohort="language"):
    projected = sessions(sample)
    turns = sum(len(s["messages"]) for s in projected)
    with tempfile.TemporaryDirectory(prefix="rill-session-") as scratch:
        root = Path(scratch)
        home = root / "home"
        home.mkdir(mode=0o700)
        stimuli = root / "sessions.json"
        payload = {"titles": titles(cohort), "sessions": projected}
        stimuli.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
        command = [
            str(app),
            "--ui-state",
            STATE,
            "--ui-evaluation",
            str(stimuli),
            "--ui-window-preview",
            "no",
            "--ui-snapshot",
            str(root / "frame.png"),
        ]
        env = {k: os.environ[k] for k in ("TMPDIR", "PATH", "LANG") if k in os.environ}
        env.update(HOME=str(home), CFFIXED_USER_HOME=str(home))
        # The device preview allows up to 30 seconds to settle each turn.
        try:
            process = subprocess.run(
                command,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                env=env,
                timeout=60 + 30 * turns,
                check=False,
            )
            status, output = process.returncode, process.stdout
        except subprocess.TimeoutExpired as error:
            status, output = "timeout", error.stdout or b""
    rows, marker = trace(output, coordinates(projected))
    results = score(sample, rows)
    complete = status == 0 and len(rows) == turns and marker
    return {
        "exit": status,
        "marker": marker,
        "complete": complete,
        "summary": summarize(results, complete),
        "cases": results,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--cohort", choices=COHORTS, default="language")
    parser.add_argument("--app", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    sample = cases(args.cohort)
    if args.check and not (args.app or args.out):
        print(json.dumps(plan(sample, args.cohort), sort_keys=True))
        return
    if args.check or not args.app or not args.out:
        parser.error("Supply --check or both --app and --out")
    app = args.app.resolve(strict=True)
    if platform.system() != "Darwin" or not app.is_file() or not os.access(app, os.X_OK):
        parser.error("Requires an executable DEBUG build on macOS")
    code = app.read_bytes()
    if not all(token in code for token in (STATE.encode(), b"--ui-evaluation", MARKER, DONE)):
        parser.error("Missing the isolated session evaluation harness")
    report = {
        "plan": plan(sample, args.cohort),
        "binarySHA256": hashlib.sha256(code).hexdigest(),
        "runnerSHA256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "provider": "apple.device",
        "model": "system default",
        "locale": "en",
        "os": platform.mac_ver()[0],
        "arch": platform.machine(),
        "started": datetime.now(timezone.utc).isoformat(),
    }
    del code
    with args.out.open("x", encoding="utf-8") as output:
        attempt = run(app, sample, args.cohort)
        report["attempts"] = [attempt]
        report["finished"] = datetime.now(timezone.utc).isoformat()
        json.dump(report, output, separators=(",", ":"))
        output.write("\n")
    print(json.dumps(attempt["summary"], sort_keys=True))
    if not attempt["complete"]:
        raise SystemExit("Incomplete run recorded. Preserve this report.")


if __name__ == "__main__":
    main()
