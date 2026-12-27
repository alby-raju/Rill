"""Verify the Intel CI result before handing a fresh app to local release signing."""

import hashlib
import json
import os
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
import threading
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = "alby-raju/Rill"
INPUT = "rill-intel-signing-input"
LIMIT = 512 * 1024 * 1024
HDIUTIL = "/usr/bin/hdiutil"
CODESIGN = "/usr/bin/codesign"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(block)
    return checksum.hexdigest()


def gh(path):
    return ["gh", "api", "--hostname", "github.com", f"repos/{REPO}/actions/{path}"]


def artifact(run_id, commit):
    path = f"runs/{run_id}"
    run = json.loads(subprocess.check_output(gh(path), timeout=45))
    require(
        run["id"] == run_id
        and run["repository"]["full_name"] == run["head_repository"]["full_name"] == REPO
        and run["path"] == ".github/workflows/swift.yml"
        and run["event"] == "workflow_dispatch"
        and run["head_branch"] == "main"
        and run["head_sha"] == commit
        and run["status"] == "completed"
        and run["conclusion"] == "success",
        "Expected a successful Swift CI dispatch on the approved main revision",
    )
    result = json.loads(subprocess.check_output(gh(path + "/artifacts?per_page=100"), timeout=45))
    matches = [a for a in result["artifacts"] if a["name"] == INPUT]
    require(
        result["total_count"] == len(result["artifacts"]) and len(matches) == 1,
        "Expected one Intel signing input",
    )
    item = matches[0]
    require(
        type(item["id"]) is int
        and item["id"] > 0
        and item["expired"] is False
        and type(item["size_in_bytes"]) is int
        and 0 < item["size_in_bytes"] <= LIMIT
        and re.fullmatch(r"sha256:[0-9a-f]{64}", item.get("digest") or ""),
        "Missing, expired or invalid Intel signing input",
    )
    return item


def download(item, target):
    command = gh(f"artifacts/{item['id']}/zip")
    remaining = item["size_in_bytes"]
    with target.open("xb") as output, subprocess.Popen(command, stdout=subprocess.PIPE) as process:
        deadline = threading.Timer(240, process.kill)
        deadline.start()
        try:
            while block := process.stdout.read(1024 * 1024):
                remaining -= len(block)
                require(remaining >= 0, "Oversized Intel artifact")
                output.write(block)
            require(process.wait() == 0 and remaining == 0, "Incomplete Intel artifact")
        finally:
            deadline.cancel()
            if process.poll() is None:
                process.kill()
    require("sha256:" + digest(target) == item["digest"], "GitHub artifact digest mismatch")


def extract(archive, image, commit):
    sidecar = image.with_suffix(".provenance.json").name
    names = {image.name, sidecar, "installed-image.json", "installed-cli-tls.json"}
    with zipfile.ZipFile(archive) as bundle:
        require(
            len(bundle.infolist()) == len(names) and set(bundle.namelist()) == names,
            "Unexpected Intel archive entries",
        )
        for entry in bundle.infolist():
            require(
                entry.orig_filename == entry.filename
                and stat.S_IFMT(entry.external_attr >> 16) in (0, stat.S_IFREG)
                and 0 < entry.file_size <= (LIMIT if entry.filename == image.name else 65536),
                "Unsafe Intel archive entry",
            )
        with bundle.open(image.name) as source, image.open("xb") as output:
            shutil.copyfileobj(source, output)
        provenance = json.loads(bundle.read(sidecar))
        installed = json.loads(bundle.read("installed-image.json"))
        cli = json.loads(bundle.read("installed-cli-tls.json"))
    require(
        provenance["artifact"] == image.name
        and provenance["sourceCommit"] == commit
        and provenance["dirtySource"] is False
        and provenance["architecture"] == "x86_64"
        and provenance["signing"] == "ad-hoc development; not notarized"
        and provenance["packageResolvedSHA256"] == digest(ROOT / "Package.resolved")
        and provenance["noticesSHA256"] == digest(ROOT / "THIRD_PARTY_NOTICES.txt")
        and installed == {**provenance, "mountedSignature": "verified", "sha256": digest(image)},
        "Intel image provenance or checksum mismatch",
    )
    require(
        cli["sourceCommit"] == commit
        and cli["architecture"] == "x86_64"
        and cli["requests"] == 600
        and cli["result"] == cli["workflows"]["result"] == "passed"
        and {"fish", "bash", "zsh"} <= cli["shells"].keys()
        and re.fullmatch(r"[0-9a-f]{64}", cli["archiveSHA256"]),
        "Missing Intel CLI acceptance evidence",
    )


def verify(app, version, build):
    require(app.is_dir() and not app.is_symlink(), "Missing Intel app")
    # package.sh emits a self-contained tree with no links or special files.
    size = 0
    for count, path in enumerate(app.rglob("*"), 1):
        info = path.lstat()
        size += info.st_size
        require(
            count <= 10000
            and size <= 2 * LIMIT
            and (stat.S_ISDIR(info.st_mode) or stat.S_ISREG(info.st_mode)),
            "Unsafe app contents",
        )
    contents = app / "Contents"
    plist = contents / "Info.plist"
    require(plist.stat().st_size <= 65536, "Oversized Intel app metadata")
    info = plistlib.loads(plist.read_bytes())
    require(
        info["CFBundleIdentifier"] == "app.rill.workbench"
        and info["CFBundleExecutable"] == "Rill"
        and info["CFBundleShortVersionString"] == version
        and info["CFBundleVersion"] == build
        and "RillReleaseTag" not in info
        and "RillSourceRevision" not in info,
        "Unexpected Intel application metadata",
    )
    for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
        require(digest(contents / "Resources" / name) == digest(ROOT / name), f"Stale {name}")
    for name in ("MacOS/Rill", "Helpers/rill", "Resources/protoc"):
        binary = contents / name
        arch = subprocess.check_output(["/usr/bin/lipo", "-archs", binary], timeout=10)
        require(arch.strip() == b"x86_64", f"Unexpected architecture in {name}")
        target = app if name == "MacOS/Rill" else binary
        subprocess.run([CODESIGN, "--verify", "--deep", "--strict", target], check=True, timeout=60)
        signature = subprocess.check_output(
            [CODESIGN, "-dv", target], stderr=subprocess.STDOUT, timeout=15
        )
        require(b"Signature=adhoc" in signature.splitlines(), "Expected ad-hoc Intel input")


def stage_intel(run_id: int, commit: str, version: str, build: str, app: Path) -> None:
    require(
        type(run_id) is int
        and run_id > 0
        and re.fullmatch("[0-9a-f]{40}", commit)
        and re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version),
        "Invalid Intel signing request",
    )
    require(not os.path.lexists(app), "Use a fresh signing directory without Rill.app")
    item = artifact(run_id, commit)
    app.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=app.parent) as temporary:
        archive = Path(temporary) / "input.zip"
        image = archive.parent / f"Rill-{version}-x86_64-development.dmg"
        download(item, archive)
        extract(archive, image, commit)
        subprocess.run([HDIUTIL, "verify", "-quiet", image], check=True, timeout=90)
        # Keep the mount outside recursive cleanup if detach fails.
        folder = Path(tempfile.mkdtemp(prefix="rill-intel-"))
        mount = folder / "volume"
        candidate = archive.parent / "Rill.app"
        subprocess.run(
            [
                HDIUTIL,
                "attach",
                "-readonly",
                "-quiet",
                "-nobrowse",
                "-noautoopen",
                "-mountpoint",
                mount,
                image,
            ],
            check=True,
            timeout=60,
        )
        try:
            source = mount / "Rill.app"
            verify(source, version, build)
            shutil.copytree(source, candidate, symlinks=True)
        finally:
            subprocess.run([HDIUTIL, "detach", "-quiet", mount], check=True, timeout=45)
            if mount.exists():
                mount.rmdir()
            folder.rmdir()
        verify(candidate, version, build)
        require(not os.path.lexists(app), "Refusing to replace an existing app")
        candidate.rename(app)
