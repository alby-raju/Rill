#!/usr/bin/env python3
"""Gate release preparation on a new source tag and successful exact-revision checks."""

import argparse
import json
import os
import re
import subprocess
from pathlib import Path


def api(path):
    return json.loads(subprocess.check_output(["gh", "api", path], text=True))


def main():
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument("tag")
    parser.add_argument("--stable", action="store_true")
    args = parser.parse_args()
    tag = args.tag
    version_source = Path("Sources/RillCore/Support/RillVersion.swift").read_text()
    version = re.search(r'"(\d+\.\d+\.\d+)"', version_source).group(1)
    if args.stable:
        if tag != "v" + version:
            raise ValueError("Expected the stable source tag v" + version)
    elif not re.fullmatch(r"v" + re.escape(version) + r"-dev\.[1-9][0-9]{0,8}", tag):
        raise ValueError("Tag must match the source version: v" + version + "-dev.N")
    if os.environ["GITHUB_REF"] != "refs/heads/main":
        raise ValueError("Release workflow must run on main")
    repository = os.environ["GITHUB_REPOSITORY"]
    sha = os.environ["GITHUB_SHA"]
    if not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise ValueError("Expected a full commit SHA")
    if args.stable:
        if repository != "alby-raju/Rill":
            raise ValueError("Expected Rill's canonical repository")
        if api(f"repos/{repository}/commits/main")["sha"] != sha:
            raise ValueError("Stable release requires the current main revision")
        if api(f"repos/{repository}/immutable-releases")["enabled"] is not True:
            raise ValueError("Immutable releases must be enabled")
    # Ask GitHub to match exactly; a failed lookup must not be mistaken for no tag.
    refs = api(f"repos/{repository}/git/matching-refs/tags/{tag}")
    if any(ref["ref"] == "refs/tags/" + tag for ref in refs):
        raise ValueError("Tag already exists; never replace release tags")
    page = 1
    while True:
        releases = api(f"repos/{repository}/releases?per_page=100&page={page}")
        if any(release["tag_name"] == tag for release in releases):
            raise ValueError("Release or draft already exists")
        if len(releases) < 100:
            break
        page += 1
    runs = api(f"repos/{repository}/commits/{sha}/check-runs?per_page=100")["check_runs"]
    required = (
        "PR validation",
        "Release compatibility",
        "Dependency vulnerability scan",
        "Security scan / swift",
        "Security scan / python",
    )
    for name in required:
        # Match the GitHub Actions app pinned in the default branch ruleset.
        # A pending or failed rerun supersedes an earlier success for this commit.
        matches = [
            run
            for run in runs
            if run["name"] == name
            and run.get("head_sha") == sha
            and (run.get("app") or {}).get("id") == 15368
            and run["app"].get("slug") == "github-actions"
        ]
        latest = max(matches, key=lambda run: run["id"], default={})
        if latest.get("status") != "completed" or latest.get("conclusion") != "success":
            raise ValueError("Required successful check missing: " + name)
    print("Validated new release tag, main revision and CI/security checks.")


if __name__ == "__main__":
    main()
