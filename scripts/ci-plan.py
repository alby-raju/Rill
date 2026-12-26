#!/usr/bin/env python3
"""Route quick PR checks, nightly native tests and extended compatibility runs."""

import json
import os
import subprocess
from pathlib import Path

PRIMARY = {"runner": "macos-15", "xcode": "26.3"}
FULL = [
    PRIMARY,
    {"runner": "macos-15", "xcode": "26.2"},
    {"runner": "macos-15-intel", "xcode": "26.3"},
]
ROOT_DOCS = {
    "README.md",
    "CONTRIBUTING.md",
    "SECURITY.md",
    "SUPPORT.md",
    "CHANGELOG.md",
    "ROADMAP.md",
}


def docs_only(paths):
    return bool(paths) and all(
        name in ROOT_DOCS
        or (name.startswith("docs/") and Path(name).suffix in {".md", ".csv", ".png"})
        for name in paths
    )


def repository_only(paths):
    # These Python files have dedicated tests, workflow lint and Python CodeQL.
    # Unknown files, workflows and product changes still get the full fast checks.
    planning = {
        "scripts/ci-plan.py",
        "scripts/check-docs.py",
        "scripts/tests/test_repository_checks.py",
    }
    return bool(paths) and all(
        docs_only([name])
        or name in planning
        or (
            Path(name).parent.as_posix()
            in {".github/DISCUSSION_TEMPLATE", ".github/ISSUE_TEMPLATE"}
            and Path(name).suffix == ".yml"
        )
        for name in paths
    )


def validation_plan(event, changed, schedule="", dispatch=""):
    if event in ("pull_request", "push"):
        tier = "fast"
    elif event == "schedule":
        tier = "weekly" if schedule == "41 3 * * 0" else "nightly"
    elif event == "workflow_dispatch" and dispatch in ("", "nightly", "weekly", "release"):
        tier = dispatch or "release"
    else:
        raise ValueError("Unsupported CI event or tier")
    web = event != "pull_request" or not repository_only(changed)
    matrix = {"fast": [], "nightly": [PRIMARY], "weekly": FULL, "release": FULL}[tier]
    return tier, web, {"include": matrix}


def main():
    event = os.environ["GITHUB_EVENT_NAME"]
    changed = []
    if event == "pull_request":
        # Include both sides of renames/deletions, so moving source into docs cannot skip CI.
        changed = (
            subprocess.check_output(
                [
                    "git",
                    "diff",
                    "--no-renames",
                    "--name-only",
                    "-z",
                    os.environ["BASE_SHA"],
                    os.environ["HEAD_SHA"],
                ],
            )
            .decode()
            .rstrip("\0")
            .split("\0")
        )
    tier, web, matrix = validation_plan(
        event, changed, os.environ.get("SCHEDULE", ""), os.environ.get("DISPATCH_TIER", "")
    )
    native = bool(matrix["include"])
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        output.write("tier=" + tier + "\n")
        output.write("web=" + str(web).lower() + "\n")
        output.write("native=" + str(native).lower() + "\n")
        output.write("matrix=" + json.dumps(matrix) + "\n")
    print("Tier:", tier, "native checks required:", native, "matrix:", json.dumps(matrix))


if __name__ == "__main__":
    main()
