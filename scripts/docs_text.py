"""Keep source-build examples current and check the hand-grouped CLI reference."""

import json
import re
from collections import Counter
from pathlib import Path

VERSION = "Sources/RillCore/Support/RillVersion.swift"
DISCOVERY = "Sources/RillCLI/DiscoveryCommands.swift"
REFERENCE = "docs/CLI-REFERENCE.md"
INPUTS = (VERSION, DISCOVERY, REFERENCE)
TESTING = "docs/TESTING.md"
HANDBOOK = ("docs/FEATURES.md", "docs/RUN-INVESTIGATION.md")
OUTPUTS = (*HANDBOOK, TESTING, "verification/README.md")


def _source_field(source: str, field: str, pattern: str) -> str:
    values = re.findall(rf'^ +public static let {field} = "([^"]*)"$', source, re.MULTILINE)
    if len(values) != 1 or not re.fullmatch(pattern, values[0]):
        raise ValueError(f"{VERSION} must declare one valid {field}")
    return values[0]


def _check_commands(root: Path) -> None:
    source = (root / DISCOVERY).read_text(encoding="utf-8")
    arrays = re.findall(r"^ *static let commandNames = \[([^\]]*)\] *$", source, re.MULTILINE)
    if len(arrays) != 1:
        raise ValueError(f"Expected one commandNames array in {DISCOVERY}")
    # The Swift array uses string literals and permits a trailing comma.
    try:
        commands = json.loads("[" + arrays[0].rstrip().removesuffix(",") + "]")
    except ValueError as error:
        raise ValueError(f"Cannot parse commandNames in {DISCOVERY}") from error
    if not commands or not all(
        isinstance(name, str) and re.fullmatch(r"[a-z][a-z0-9-]*", name) for name in commands
    ):
        raise ValueError(f"Invalid commandNames in {DISCOVERY}")

    reference = (root / REFERENCE).read_text(encoding="utf-8")
    header = "| Goal | Commands |\n|---|---|\n"
    if reference.count(header) != 1:
        raise ValueError(f"Expected one command table in {REFERENCE}")
    rows = reference.partition(header)[2].partition("\n\n")[0].splitlines()
    documented = []
    for row in rows:
        match = re.fullmatch(r"\| [^|]+ \| (.+) \|", row)
        if not match or not re.fullmatch(r"`[^`]+`(?:, `[^`]+`)*", match[1]):
            raise ValueError(f"Malformed command row in {REFERENCE}: {row}")
        documented.extend(re.findall(r"`([^`]+)`", match[1]))

    for path, names in ((DISCOVERY, commands), (REFERENCE, documented)):
        duplicates = sorted(name for name, count in Counter(names).items() if count > 1)
        if duplicates:
            raise ValueError(f"Duplicate commands in {path}: {', '.join(duplicates)}")
    missing = sorted(set(commands) - set(documented))
    obsolete = sorted(set(documented) - set(commands))
    if missing or obsolete:
        raise ValueError(
            f"Update {REFERENCE} command table. Missing {missing}, obsolete {obsolete}"
        )


def render(root: Path) -> dict[Path, str]:
    """Return complete documents without writing. Only the exact lines below are managed."""
    root = root.resolve()
    _check_commands(root)
    source = (root / VERSION).read_text(encoding="utf-8")
    part = r"(?:0|[1-9][0-9]{0,8})"
    version = _source_field(source, "number", rf"{part}\.{part}\.{part}")
    build = _source_field(source, "build", r"[1-9][0-9]*")

    documents = {}
    for name in OUTPUTS:
        path = root / name
        text = path.read_text(encoding="utf-8")
        templates = ["**Source version** · Rill {version} (build {build})"]
        if name == TESTING:
            # Keep published release examples and download URLs independent of source bumps.
            templates.extend(
                [
                    "python3 scripts/stable-release.py plan v{version}",
                    '  ".build/development/RillCLI-{version}-arm64-development.zip"',
                ]
            )
        for template in templates:
            pattern = re.escape(template).replace(r"\{version\}", r"[0-9]+\.[0-9]+\.[0-9]+")
            pattern = pattern.replace(r"\{build\}", r"[0-9]+")
            line = template.format(version=version, build=build)
            text, count = re.subn(f"^{pattern}$", line, text, flags=re.MULTILINE)
            if count != 1:
                raise ValueError(f"Expected one line in {name} matching {template}")
        documents[path] = text
    return documents
