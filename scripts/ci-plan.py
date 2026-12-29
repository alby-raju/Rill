#!/usr/bin/env python3
"""Choose browser coverage for pull requests and main pushes."""

import os
import subprocess
from pathlib import Path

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
    # These Python files have dedicated tests, workflow lint and mandatory security scans.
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


def browser_required(event, changed):
    if event == "push":
        return True
    if event == "pull_request":
        return not repository_only(changed)
    raise ValueError("Unsupported validation event")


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
    web = browser_required(event, changed)
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        output.write("web=" + str(web).lower() + "\n")


if __name__ == "__main__":
    main()
