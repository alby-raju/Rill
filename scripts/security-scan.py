#!/usr/bin/env python3
"""Run both security analyzers on the entire tracked language inventory."""

import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RULES = ROOT / "scripts/security-rules"
VERSION = "2.2.0"
# GitHub release assets. Never run a download, cache hit or override without verification.
ASSETS = {
    ("Linux", "x86_64"): (
        "opengrep_linux_x86",
        "c5c4eaa125fb86348107e90faedee4fb8dfcd69b02eede3d035a7dd798e73a74",
    ),
    ("Darwin", "arm64"): (
        "opengrep_osx_arm64",
        "d7883ca87e3f6370cf3c86719ac478c688bbc91a6a959b52ed513b4e55f26618",
    ),
    ("Darwin", "x86_64"): (
        "opengrep_osx_x86",
        "764387bef0eab6ce0ce211c4e7c515530a772c1bd08c28e6863963bbe77035fc",
    ),
}
SUFFIX = {"python": ".py", "swift": ".swift"}


def executable(work):
    name, expected = ASSETS[platform.system(), platform.machine()]
    tool = work / "opengrep"
    local = os.environ.get("RILL_OPENGREP")
    if local:
        shutil.copyfile(local, tool)
    else:
        url = f"https://github.com/opengrep/opengrep/releases/download/v{VERSION}/{name}"
        subprocess.run(
            [
                "/usr/bin/curl",
                "-q",
                "--proto",
                "=https",
                "-fsSL",
                "--max-time",
                "180",
                "--retry",
                "2",
                "--max-filesize",
                "240000000",
                "--output",
                tool,
                url,
            ],
            check=True,
            timeout=300,
        )
    digest = hashlib.sha256()
    with tool.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != expected:
        raise ValueError("Opengrep checksum mismatch")
    tool.chmod(0o700)
    return tool


def inventory(language):
    tracked = subprocess.check_output(["git", "ls-files", "-z"], timeout=30)
    paths = [Path(p) for p in tracked.decode().split("\0") if p.lower().endswith(SUFFIX[language])]
    if not paths:
        raise ValueError("No tracked sources")
    for path in paths:
        if not path.is_file() or path.resolve() != ROOT / path or not str(path).isprintable():
            raise ValueError("Missing, linked or invalid source path")
    return paths


# Only these two libcurl toggles inside the explicit CLI opt-out are expected.
# Pin the default and the adjacent switch branch, not the file or a line number.
CLI_FLAG = """        let verification = options.value("verify") ?? "yes"
        switch verification.lowercased() {
        case "yes", "true": break
        case "no", "false":
            try number(CURLOPT_SSL_VERIFYPEER, 0)
            try number(CURLOPT_SSL_VERIFYHOST, 0)
        default: try text(CURLOPT_CAINFO, verification)
        }"""


def reviewed_tls(path, line, text):
    if path != "Sources/RillCLI/Terminal/TerminalTransfer.swift" or text.count(CLI_FLAG) != 1:
        return False
    start = text[: text.index(CLI_FLAG)].count("\n") + 1
    return line in (start + 4, start + 5)


def verify(report, status, expected, language):
    if (
        report["version"] != VERSION
        or report["errors"] != []
        or report["skipped_rules"] != []
        or (set(report["paths"]["scanned"]) - {".semgrepignore"}) != expected
        or not expected
        or (language == "python" and "Python" not in report["interfile_languages_used"])
        or not isinstance(report["results"], list)
        or status != int(bool(report["results"]))
    ):
        raise ValueError("Opengrep failed, skipped rules, or did not analyze every source")
    hits = []
    for finding in report["results"]:
        path, line, rule = finding["path"], finding["start"]["line"], finding["check_id"]
        if path not in expected or not re.fullmatch(r"[\w.-]+", rule) or not isinstance(line, int):
            raise ValueError("Invalid finding")
        hits.append((path, line, rule))
    return hits


def run_engine(tool, rules, directory, paths, language):
    # The scratch tree contains only tracked source files. No repository ignore
    # patterns, downloaded rules, build products or ambient tokens enter the scan.
    (directory / ".semgrepignore").write_text("")
    result = subprocess.run(
        [
            tool,
            "scan",
            "--config",
            rules,
            "--strict",
            "--error",
            "--json",
            "--disable-nosem",
            "--no-rewrite-rule-ids",
            "--no-git-ignore",
            "--max-target-bytes=0",
            "--optimizations=none",
            "--enable-interfile",
            # Follow helper chains beyond the default three calls. Keep the
            # timeout and reject partial results instead of suppressing warnings.
            "--interfile-depth=-1",
            "--project-root",
            directory,
            "-j",
            "3",
            ".",
        ],
        cwd=directory,
        env={"HOME": str(directory.parent), "PATH": "/usr/bin:/bin"},
        capture_output=True,
        timeout=240,
    )
    # Reports include source fragments. Only expose the location and rule in CI.
    if result.returncode not in (0, 1):
        raise ValueError(f"Opengrep failed with exit status {result.returncode}")
    return verify(json.loads(result.stdout), result.returncode, set(map(str, paths)), language)


def opengrep(work, paths, language):
    tool = executable(work)
    rules = RULES / f"{language}.yml"
    ids = re.findall(r"^  - id: ([\w.-]+)$", rules.read_text(), re.M)
    if not ids or len(ids) != len(set(ids)):
        raise ValueError("Missing or duplicate rule IDs")
    controls = work / "controls"
    controls.mkdir()
    cases = {}
    for example in (RULES / language).glob("*.txt"):
        path = Path(example.stem + SUFFIX[language])
        sample = example.read_bytes().replace(b"RILL_SYNTHETIC_TOKEN", b"ghp_" + b"A" * 36)
        (controls / path).write_bytes(sample)
        cases[str(path)] = example.stem
    hits = run_engine(tool, rules, controls, cases, language)
    if (
        {rule for _, _, rule in hits} != set(ids)
        or any(cases[path] != "unsafe" for path, _, _ in hits)
        or "safe" not in cases.values()
    ):
        raise ValueError("Security controls failed for " + language)
    print(f"Opengrep {VERSION}: {len(ids)} rules verified against positive and negative controls")
    directory = work / "sources"
    directory.mkdir()
    for path in paths:
        (directory / path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, directory / path)
    hits = run_engine(tool, rules, directory, paths, language)
    failures = 0
    for path, line, rule in hits:
        if rule == "swift.transport-verification" and reviewed_tls(
            path, line, (directory / path).read_text()
        ):
            print(f"Checked explicit CLI --verify opt-out at {path}:{line}")
            continue
        print(f"{path}:{line} {rule}", file=sys.stderr)
        failures += 1
    if failures:
        raise ValueError(f"{failures} blocking Opengrep findings")
    print(f"Opengrep passed for all {len(paths)} {language} files")


def swift(work, paths):
    info = json.loads(subprocess.check_output(["swiftc", "-print-target-info"], timeout=30))
    host = Path(info["paths"]["runtimeResourcePath"]) / "host"
    if not (host / "SwiftSyntax.swiftmodule").exists():
        raise ValueError("SwiftSyntax unavailable in active toolchain")
    scanner = work / "swift-security"
    subprocess.run(
        [
            "swiftc",
            "-module-cache-path",
            work / "modules",
            "-I",
            host,
            "-L",
            host,
            "-Xlinker",
            "-rpath",
            "-Xlinker",
            host,
            "scripts/swift-security.swift",
            "-o",
            scanner,
        ],
        check=True,
        timeout=120,
    )
    subprocess.run([scanner, "--self-test"], check=True, timeout=60)
    result = subprocess.check_output([scanner, "--", *paths], text=True, timeout=240)
    if f"Swift security passed: {len(paths)} files" not in result.splitlines():
        raise ValueError("Incomplete SwiftSyntax scan")
    print(result.strip())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("language", choices=SUFFIX)
    language = parser.parse_args().language
    os.chdir(ROOT)
    paths = inventory(language)
    with tempfile.TemporaryDirectory(prefix="rill-security-") as scratch:
        work = Path(scratch).resolve()
        opengrep(work, paths, language)
        if language == "python":
            import python_security

            python_security.scan(paths)
        else:
            swift(work, paths)


if __name__ == "__main__":
    main()
