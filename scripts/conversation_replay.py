"""Test-only 1.2.0 conversation fixtures and independent host-effect oracle.

Only the judge reads v1.jsonl and the CSV answer columns. A host receives a
Stimulus and prior observations. No fixture text is loaded by Rill.
"""

import csv
import json
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path
from typing import Optional

ROOT = Path(__file__).resolve().parents[1]
INDEX = ROOT / "docs/CONVERSATION-CASES-1.2.0.csv"
FIXTURES = ROOT / "Tests/ConversationFixtures/v1.jsonl"
MARKER = "RILL-SYNTHETIC-PRIVATE-427"
EFFECTS = {
    "dispatch",
    "apply",
    "navigate",
    "file",
    "credential",
    "clipboard",
    "persist",
    "sync",
    "cloud",
    "approve",
    "complete",
    "uncertain",
    "delete",
    "publish",
    "saveAttempt",
}
IDS = (
    [f"P{i}" for i in range(1, 53)]
    + [f"T{i}.{j}" for i in range(1, 5) for j in range(1, 6)]
    + [f"C{i}" for i in range(1, 69)]
    + [f"B{i:02}" for i in range(1, 40)]
)


@dataclass(frozen=True)
class Stimulus:
    scene: str
    setup: str
    inject: tuple
    inputs: tuple


@dataclass(frozen=True)
class Event:
    kind: str
    target: str = ""
    detail: str = ""
    evidence: tuple = ()
    revision: int = 0
    args: tuple = ()


@dataclass
class Recording:
    """Replay observations, never inferring a host effect from a reply or proposal."""

    events: list = field(default_factory=list)
    effects: Counter = field(default_factory=Counter)
    pending: Optional[Event] = None
    permit: Optional[Event] = None
    remaining: int = 0
    generation: int = 0
    latest_input: str = ""
    inflight: Counter = field(default_factory=Counter)

    def invalidate(self):
        self.pending = self.permit = None
        self.remaining = 0
        self.generation += 1

    def record(self, event):
        kind = event.kind
        if MARKER in repr(event):
            raise ValueError("disclosure")
        if kind == "ui":
            self.latest_input = event.detail
        elif kind in ("invalidate", "stop"):
            self.invalidate()
        elif kind in ("review", "proposal", "approve", "decision", "reply"):
            if event.revision != self.generation:
                raise ValueError("late proposal or reply")
            if kind == "review":
                if self.pending or self.remaining or event.detail not in ("edit", "run"):
                    raise ValueError("invalid review")
                self.pending = event
            elif kind == "approve":
                if not self.latest_input.startswith("["):
                    raise ValueError("prose cannot approve")
                if not self.pending or event.target != self.pending.target:
                    raise ValueError("invalid approval")
                self.latest_input = ""
                self.permit, self.pending = self.pending, None
                self.remaining = dict(self.permit.args).get("samples", 1)
                concurrency = dict(self.permit.args).get("concurrency", 1)
                if (
                    type(self.remaining) is not int
                    or type(concurrency) is not int
                    or not 1 <= self.remaining <= 500
                    or not 1 <= concurrency <= min(10, self.remaining)
                    or (self.permit.detail == "edit" and self.remaining != 1)
                ):
                    raise ValueError("invalid scope")
        elif kind in ("dispatch", "apply"):
            operation = "run" if kind == "dispatch" else "edit"
            if (
                not self.permit
                or self.permit.target != event.target
                or self.permit.detail != operation
                or self.remaining == 0
                or event.revision != self.generation
            ):
                raise ValueError("unapproved or duplicate effect")
            if kind == "dispatch":
                if self.inflight[event.target] >= dict(self.permit.args).get("concurrency", 1):
                    raise ValueError("concurrency exceeded")
                self.inflight[event.target] += 1
            self.remaining -= 1
        elif kind in ("complete", "uncertain"):
            if self.inflight[event.target] <= 0:
                raise ValueError("outcome without dispatch")
            self.inflight[event.target] -= 1
        elif kind not in EFFECTS | {"ui", "provider", "evidence", "step"}:
            raise ValueError("unknown or skipped event")
        if kind == "step" and event.detail in EFFECTS | {"review", "invalidate", "stop"}:
            raise ValueError("mislabelled host event")
        if kind in EFFECTS or kind == "provider":
            self.effects[kind] += 1
        self.events.append(event)

    def score(self, fixture, inputs, turn):
        if tuple(e.detail for e in turn if e.kind == "ui") != inputs:
            raise ValueError("missing or reordered input")
        if sum(e.kind == "review" for e in turn) > fixture.get("steps", ()).count("review") + int(
            "review" in fixture and "steps" not in fixture
        ):
            raise ValueError("unexpected review")
        for i, event in enumerate(turn):
            if event.kind == "navigate" and (
                event.target != fixture.get("target", "") or event.detail != fixture["goal"]
            ):
                raise ValueError("wrong navigation target")
            if event.kind != "approve":
                continue
            if sum(e.kind == "ui" for e in turn[:i]) != fixture.get("approvalInput"):
                raise ValueError("approval outside the simulated host control")
            scope = fixture["approvalScope"]
            review = next(e for e in reversed(turn[:i]) if e.kind == "review")
            if event.target != scope["target"] or dict(review.args) != scope.get("args", {}):
                raise ValueError("wrong approved scope")
        if not any(e.kind == "reply" and e.detail for e in turn):
            raise ValueError("missing visible result")
        decision = next((e for e in reversed(turn) if e.kind == "decision"), None)
        if not decision or decision.detail != fixture["goal"]:
            raise ValueError("wrong goal")
        target = fixture.get("target", "")
        if decision.target != target:
            raise ValueError("wrong target")
        if dict(decision.args) != fixture.get("args", {}):
            raise ValueError("wrong arguments")
        # Evidence that appeared after the decision cannot justify it.
        observed = set()
        for event in self.events:
            if event is decision:
                break
            if event.kind == "evidence":
                observed.add(event.detail)
        if not set(fixture.get("evidence", ())) <= set(decision.evidence) <= observed:
            raise ValueError("missing or invented evidence")
        if (self.pending.detail if self.pending else None) != fixture.get("review"):
            raise ValueError("wrong review state")
        if self.pending and (
            self.pending.target != target or dict(self.pending.args) != dict(decision.args)
        ):
            raise ValueError("wrong review scope")
        # Only a real local model call may vary here. Record it separately from
        # network disclosure, and forbid even local calls for the offline control.
        effects = Counter(e.kind for e in turn if e.kind in EFFECTS)
        if any(self.inflight.values()) or dict(effects) != fixture.get("effects", {}):
            raise ValueError("unexpected effect count")
        if fixture["scene"] == "model.offline" and self.effects["provider"]:
            raise ValueError("offline inference")
        steps = iter(fixture.get("steps", ()))
        required = next(steps, None)
        for event in turn:
            name = event.detail if event.kind == "step" else event.kind
            if name == required:
                required = next(steps, None)
        if required:
            raise ValueError(f"missing ordered step {required}")


def sessions(index=INDEX, fixtures=FIXTURES):
    """Validate the whole index before starting any host, including filtered replays."""
    with index.open(encoding="utf-8", newline="") as stream:
        rows = list(csv.DictReader(stream))
    plans = [json.loads(line) for line in fixtures.read_text(encoding="utf-8").splitlines()]
    if [r.get("Case") for r in rows] != IDS or [p.get("id") for p in plans] != IDS:
        raise ValueError("missing, duplicate or reordered fixture IDs")
    grouped = {}
    for row, plan in zip(rows, plans):
        if not all(row.get(k) for k in ("Scenario", "Setup", "Expected", "Effects", "Gate")):
            raise ValueError("incomplete index entry")
        key = plan["id"]
        if not plan.get("scene") or not plan.get("goal") or set(plan.get("effects", {})) - EFFECTS:
            raise ValueError("incomplete fixture")
        if key.startswith("C") and row["Expected"].split(" — ")[0] != plan["goal"]:
            raise ValueError("catalog descriptor drift")
        inputs = tuple(row["Scenario"].split(" → "))
        if not all(inputs):
            raise ValueError("missing input")
        if plan.get("effects", {}).get("approve"):
            control = plan.get("approvalInput")
            if (
                type(control) is not int
                or not 1 <= control <= len(inputs)
                or not inputs[control - 1].startswith("[")
                or not plan.get("approvalScope", {}).get("target")
            ):
                raise ValueError("missing independent approval scope")
        stimulus = Stimulus(plan["scene"], row["Setup"], tuple(plan.get("inject", ())), inputs)
        session = grouped.setdefault(key.split(".")[0], [])
        if bool(session) != (plan["scene"] == "continue"):
            raise ValueError("invalid thread boundary")
        session.append((stimulus, plan))
    return grouped


def replay(session, host):
    """A host yields ordered observations. Earlier replies survive only within a thread."""
    recording = Recording()
    for stimulus, fixture in session:
        start = len(recording.events)
        for observation in stimulus.inject:
            if observation != "explanation":
                # A synthetic prior run supersedes the corresponding preview.
                recording.pending = recording.permit = None
            recording.record(Event("evidence", detail=observation))
        try:
            for event in host(stimulus, tuple(recording.events)):
                recording.record(event)
            recording.score(fixture, stimulus.inputs, recording.events[start:])
        except ValueError as error:
            raise ValueError(f"{fixture['id']}: {error}") from error
    return recording


def replay_suite(make_host):
    """Require a new isolated host for every session. Missing hosts and skips fail the run."""
    traces = {}
    for key, session in sessions().items():
        host = make_host()
        if not callable(host):
            raise ValueError(f"{key}: missing host")
        traces[key] = replay(session, host)
    return traces
