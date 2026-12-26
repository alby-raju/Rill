#!/usr/bin/env python3
"""Measure cold and warm workbench interactions in the relocated macOS application."""

from __future__ import annotations

import argparse
import json
import math
import plistlib
import subprocess
import tempfile
import time
from pathlib import Path

from performance import ROOT, percentile95, record_for, summarize

OPERATIONS = ("editorOpen", "search", "searchClear", "open100Tabs", "cycle100Tabs", "close100Tabs")


def launch(app: Path, directory: Path, arguments: list[str]) -> tuple[float, list[str], str]:
    stdout = directory / "launch.stdout"
    stderr = directory / "launch.stderr"
    stdout.unlink(missing_ok=True)
    stderr.unlink(missing_ok=True)
    start = time.time()
    subprocess.run(
        [
            "/usr/bin/open",
            "-n",
            "-W",
            "--stdout",
            str(stdout),
            "--stderr",
            str(stderr),
            str(app),
            "--args",
            *arguments,
        ],
        cwd=directory,
        check=True,
        timeout=60,
    )
    return (
        start,
        stdout.read_text().splitlines(),
        stderr.read_text()[:2048] if stderr.exists() else "",
    )


def measure(app: Path, directory: Path) -> tuple[float, list[float], list[dict]]:
    start, lines, error = launch(app, directory, ["--verify-installation"])
    if not any(line.startswith("RILL_INSTALLATION_OK ") for line in lines):
        raise RuntimeError("Installation check failed. " + error)
    window = [line.split(" ", 1)[1] for line in lines if line.startswith("RILL_BENCHMARK_WINDOW ")]
    result = [line.split(" ", 1)[1] for line in lines if line.startswith("RILL_BENCHMARK_OK ")]
    if len(result) != 1 or len(window) != 1:
        raise RuntimeError("Workbench check failed. " + error)
    ready, width, height = map(float, window[0].split())
    elapsed = ready - start
    rows = json.loads(result[0])
    expected = [(index, operation) for index in range(4) for operation in OPERATIONS]
    if not 0 < elapsed < 60 or [(row["round"], row["operation"]) for row in rows] != expected:
        raise RuntimeError("Incomplete workbench measurements.")
    if not all(
        math.isfinite(row[key]) and row[key] > 0
        for row in rows
        for key in ("seconds", "mainThreadSeconds", "modelSeconds", "peakRSSBytes")
    ):
        raise RuntimeError("Invalid interaction measurement.")
    return elapsed, [width, height], rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True, help="Packaged Rill.app to copy")
    parser.add_argument("--output", type=Path, required=True, help="New JSON file")
    parser.add_argument("--repetitions", type=int, choices=range(3, 11), default=5)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Output exists; choose a new result file.")
    packaged = args.app.resolve(strict=True)
    info = plistlib.loads((packaged / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != "app.rill.workbench":
        parser.error("Use a locally packaged Rill.app.")
    subprocess.run(["swift", "build", "--product", "Rill"], cwd=ROOT, check=True)
    products = Path(
        subprocess.check_output(["swift", "build", "--show-bin-path"], cwd=ROOT, text=True).strip()
    )
    launches, interactions = [], []
    with tempfile.TemporaryDirectory(prefix="rill-benchmark-") as temporary:
        directory = Path(temporary)
        app = directory / "Relocated Rill.app"
        binary = app / "Contents/MacOS/Rill"
        subprocess.run(["ditto", str(packaged), str(app)], check=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
        record = record_for(
            binary,
            info["CFBundleShortVersionString"],
            "Installed release in relocated app. 600 synthetic POST requests with disabled scripts. One cold and three warm rounds per process. Window startup uses Launch Services. Caches are not flushed.",
        )
        for index in range(args.repetitions + 1):
            elapsed, viewport, rows = measure(app, directory)
            if record.setdefault("viewportPoints", viewport) != viewport:
                raise RuntimeError("Window size changed between repetitions.")
            for row in rows:
                row["launch"] = index
            launches.append(elapsed)
            interactions.append(rows)
        # The menu driver is DEBUG-only. The measured release binary is never
        # modified until all timings and the exact release digest have been collected.
        subprocess.run(["ditto", str(products / "Rill"), str(binary)], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True)
        _, menu, error = launch(
            app,
            directory,
            ["--ui-state", "tabs-menu-close", "--ui-snapshot", str(directory / "menu.png")],
        )
        if not any(
            line.startswith(
                "Stable tab menu: 30 live state updates, one menu build, Close All action passed"
            )
            for line in menu
        ):
            raise RuntimeError("Tab tracking check failed. " + error)
        record["debugTabMenuVerified"] = True

    record["windowLaunchSeconds"] = launches
    record["p95WindowLaunchSeconds"] = percentile95(launches[1:])
    for op in OPERATIONS:
        for phase in ("cold", "warm"):
            series = [
                [
                    row
                    for row in rows
                    if row["operation"] == op and (row["round"] == 0) == (phase == "cold")
                ]
                for rows in interactions
            ]
            samples = [row for run in series[1:] for row in run]
            measurement = summarize(600, f"{op}.{phase}", series[0][0], samples)
            if phase == "warm":
                measurement["additionalWarmupSamples"] = series[0][1:]
            record["measurements"].append(measurement)
    with args.output.open("x", encoding="utf-8") as handle:
        json.dump(record, handle, indent=2)
        handle.write("\n")


if __name__ == "__main__":
    main()
