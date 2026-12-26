"""Shared benchmark records and comparison of like-for-like measurements."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import platform
import statistics
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def hardware_value(name: str) -> str | None:
    try:
        return subprocess.check_output(
            ["/usr/sbin/sysctl", "-n", name], stderr=subprocess.DEVNULL, timeout=5, text=True
        ).strip()
    except (OSError, subprocess.SubprocessError):
        return None


def record_for(binary: Path, version: str, conditions: str) -> dict:
    return {
        "schemaVersion": 1,
        "sourceCommit": subprocess.check_output(
            ["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True
        ).strip(),
        "dirtySource": bool(
            subprocess.check_output(["git", "-C", str(ROOT), "status", "--porcelain"]).strip()
        ),
        "binarySHA256": hashlib.sha256(binary.read_bytes()).hexdigest(),
        "version": version,
        "hardware": {
            "architecture": platform.machine(),
            "logicalCPUs": os.cpu_count(),
            "processorModel": hardware_value("machdep.cpu.brand_string"),
            "physicalMemoryBytes": int(memory)
            if (memory := hardware_value("hw.memsize"))
            else None,
        },
        "os": platform.mac_ver()[0],
        "conditions": conditions,
        "measurements": [],
    }


def percentile95(values: list[float]) -> float:
    return sorted(values)[math.ceil(len(values) * 0.95) - 1]


def summarize(count: int, operation: str, first: dict, samples: list[dict]) -> dict:
    times = [sample["seconds"] for sample in samples]
    median = statistics.median(times)
    p95 = percentile95(times)
    peak = max(sample["peakRSSBytes"] for sample in samples)
    print(
        f"{count} {operation}: median={median:.4f}s p95={p95:.4f}s peak={peak / 1048576:.1f}MiB",
        flush=True,
    )
    result = {
        "requests": count,
        "operation": operation,
        "firstInvocation": first,
        "repeatedSamples": samples,
        "medianSeconds": median,
        "p95Seconds": p95,
        "maximumPeakRSSBytes": peak,
    }
    if "mainThreadSeconds" in first:
        result["p95MainThreadSeconds"] = percentile95(
            [sample["mainThreadSeconds"] for sample in samples]
        )
        result["medianInteractionsPerSecond"] = 1 / median
    else:
        result["medianRequestsPerSecond"] = count / median
    if count == 600 and operation == "list":
        result["target"] = {"metric": "p95Seconds", "limit": 0.2, "met": p95 <= 0.2}
    if operation in ("search.cold", "search.warm", "close100Tabs.cold", "close100Tabs.warm"):
        result["target"] = {
            "metric": "p95MainThreadSeconds",
            "limit": 0.1,
            "met": result["p95MainThreadSeconds"] <= 0.1,
        }
    return result


def compare(before: dict, after: dict) -> list[dict]:
    """A candidate for investigation needs two stable series on the same machine."""
    for key in ("schemaVersion", "hardware", "os", "conditions"):
        if before[key] != after[key]:
            raise ValueError(f"Different benchmark {key}.")

    if before.get("viewportPoints") != after.get("viewportPoints"):
        raise ValueError("Different desktop viewports.")
    if before.get("curlVersion") != after.get("curlVersion"):
        raise ValueError("Different curl versions.")

    def index(record):
        rows = record["measurements"]
        indexed = {(row["requests"], row["operation"]): row for row in rows}
        if not rows or len(indexed) != len(rows):
            raise ValueError("Missing or duplicate benchmark operation.")
        return indexed

    previous = index(before)
    current = index(after)
    if previous.keys() != current.keys():
        raise ValueError("Different benchmark workloads.")
    results = []
    for key, row in current.items():
        result = {"requests": key[0], "operation": key[1]}
        for metric in ("seconds", "peakRSSBytes", "mainThreadSeconds"):
            if metric == "mainThreadSeconds" and "p95MainThreadSeconds" not in row:
                continue
            series = [
                [sample[metric] for sample in entry["repeatedSamples"]]
                for entry in (previous[key], row)
            ]
            if len(series[0]) != len(series[1]) or min(map(len, series)) < 3:
                raise ValueError("Use matching repetitions (at least three).")
            if any(not math.isfinite(x) or x <= 0 for values in series for x in values):
                raise ValueError("Invalid timing or memory series.")
            medians = [statistics.median(values) for values in series]
            # A small, noisy series can still be useful to inspect but cannot gate a build.
            stable = len(series[0]) >= 5 and all(
                statistics.stdev(values) / statistics.mean(values) <= 0.1 for values in series
            )
            ratio = medians[1] / medians[0]
            result[metric] = {
                "medianChangePercent": (ratio - 1) * 100,
                "stable": stable,
                "regression": stable and ratio > 1.2,
            }
        results.append(result)
    return results


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    try:
        result = compare(
            json.loads(args.baseline.read_text(encoding="utf-8")),
            json.loads(args.candidate.read_text(encoding="utf-8")),
        )
    except (ValueError, KeyError, TypeError, OSError) as exc:
        parser.error(str(exc))
    print(json.dumps(result, indent=2))
    if any(
        metric["regression"]
        for row in result
        for metric in row.values()
        if isinstance(metric, dict)
    ):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
