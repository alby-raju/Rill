"""Render the README downloads from a published release, independent of local source."""

import json
import re
import subprocess
from pathlib import Path

REPO = "alby-raju/Rill"
START = "<!-- BEGIN published release -->"
END = "<!-- END published release -->"


def _api(endpoint: str, *options: str) -> str:
    return subprocess.check_output(
        ["gh", "api", "--hostname", "github.com", f"repos/{REPO}/{endpoint}", *options],
        encoding="utf-8",
        timeout=30,
    )


def _raw(path: str, tag: str) -> str:
    return _api(f"contents/{path}?ref={tag}", "-H", "Accept: application/vnd.github.raw+json")


def _downloads() -> str:
    release = json.loads(_api("releases/latest"))
    part = r"(?:0|[1-9][0-9]{0,8})"
    if (
        not isinstance(release, dict)
        or release.get("draft") is not False
        or release.get("prerelease") is not False
        or not release.get("published_at")
        or not re.fullmatch(rf"v{part}\.{part}\.{part}", str(release.get("tag_name")))
    ):
        raise ValueError("Expected a published stable vX.Y.Z release")
    tag = release["tag_name"]
    version = tag[1:]
    dmg = f"Rill-{version}-arm64.dmg"
    cli = f"RillCLI-{version}-arm64.zip"
    assets = release.get("assets")
    if not isinstance(assets, list):
        raise ValueError("Missing release assets")
    for name in (dmg, cli):
        matches = [a for a in assets if isinstance(a, dict) and a.get("name") == name]
        if len(matches) != 1 or matches[0].get("state") != "uploaded":
            raise ValueError(f"Expected one uploaded {name} on {tag}")

    source = _raw("Sources/RillCore/Support/RillVersion.swift", tag)
    numbers = re.findall(r'^ +public static let number = "([^"]+)"$', source, re.MULTILINE)
    builds = re.findall(r'^ +public static let build = "([1-9][0-9]*)"$', source, re.MULTILINE)
    if numbers != [version] or len(builds) != 1:
        raise ValueError(f"Missing or inconsistent RillVersion.swift for {tag}")
    manifest = _raw("Package.swift", tag)
    platforms = re.findall(r"platforms:\s*\[\.macOS\(\.v([1-9][0-9]{1,2})\)\]", manifest)
    if len(platforms) != 1:
        raise ValueError(f"Expected one minimum macOS version in Package.swift for {tag}")

    base = f"https://github.com/{REPO}/releases"
    return (
        f"**[Download for Mac]({base}/download/{tag}/{dmg})** · "
        f"[Standalone CLI]({base}/download/{tag}/{cli}) · "
        f"[Handbook](docs/README.md) · [Release notes]({base}/tag/{tag})\n\n"
        f"**Rill {version} · Build {builds[0]}**　Apple silicon · macOS {platforms[0]} or later"
    )


def render(root: Path) -> dict[Path, str]:
    """Return the refreshed README without writing it or touching historical downloads."""
    path = root.resolve() / "README.md"
    text = path.read_text(encoding="utf-8")
    before, _, rest = text.partition(START)
    _, end, after = rest.partition(END)
    if not end or text.count(START) != 1 or text.count(END) != 1:
        raise ValueError("Expected one published release block in README.md")
    return {path: f"{before}{START}\n\n{_downloads()}\n\n{END}{after}"}
