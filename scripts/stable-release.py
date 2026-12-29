#!/usr/bin/env python3
"""Prepare a signed Apple silicon image and an unpublished stable draft on the owner's Mac."""

import argparse
import hashlib
import json
import os
import platform
import plistlib
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

from package_notices import verify_app_notices, verify_cli_notices

ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = "alby-raju/Rill"
ARCH = "arm64"
SUPPORT = ("LICENSE", "THIRD_PARTY_NOTICES.txt", "Package.resolved")
BUNDLE_ID = "app.rill.workbench"
MAX_IMAGE = 512 * 1024 * 1024


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(block)
    return checksum.hexdigest()


def plan(tag):
    source = (ROOT / "Sources/RillCore/Support/RillVersion.swift").read_text()
    version = re.search(r'let number = "([0-9.]+)"', source).group(1)
    build = re.search(r'let build = "([0-9]+)"', source).group(1)
    require(
        re.fullmatch(r"v(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}", tag)
        and tag == "v" + version,
        f"Expected stable tag v{version}",
    )
    return {
        "tag": tag,
        "build": build,
        "images": {ARCH: f"Rill-{version}-{ARCH}.dmg"},
    }


def gate(args):
    require(
        platform.system() == "Darwin" and platform.machine() == ARCH, "Use an Apple silicon Mac"
    )
    require(re.fullmatch("[A-Z0-9]{10}", args.team), "Expected Apple team ID")
    require(re.fullmatch("[0-9a-f]{40}", args.commit), "Expected full source SHA")
    require(output("git", "branch", "--show-current") == "main", "Check out main")
    require(output("git", "rev-parse", "HEAD") == args.commit, "Unexpected source commit")
    require(not output("git", "status", "--porcelain"), "Use a clean checkout")
    run(
        sys.executable,
        "scripts/validate-release.py",
        args.tag,
        "--stable",
        env=dict(
            os.environ,
            GH_HOST="github.com",
            GITHUB_REF="refs/heads/main",
            GITHUB_REPOSITORY=REPOSITORY,
            GITHUB_SHA=args.commit,
        ),
    )


def team_requirement(team):
    return (
        "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
        "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists "
        f'and certificate leaf[subject.OU] = "{team}"'
    )


def verify_signature(path, team, *, image):
    # Mirror SignedUpgrade's designated requirement and Gatekeeper assessments.
    requirement = team_requirement(team)
    codesign = ["/usr/bin/codesign", "--verify", "--strict", "--all-architectures"]
    if not image:
        requirement += f' and identifier "{BUNDLE_ID}"'
        run(*codesign, "--deep", path)
    run(*codesign, "--check-notarization", "-R=" + requirement, path)
    run("/usr/bin/xcrun", "stapler", "validate", path)
    context = ["open", "--context", "context:primary-signature"] if image else ["execute"]
    run("/usr/sbin/spctl", "--assess", "--type", *context, path)


def verify_app(app, args):
    require(app.is_dir() and not app.is_symlink(), "Expected a regular Rill.app bundle")
    verify_signature(app, args.team, image=False)
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    expected = {
        "CFBundleIdentifier": BUNDLE_ID,
        "CFBundleExecutable": "Rill",
        "CFBundleShortVersionString": args.tag[1:],
        "CFBundleVersion": plan(args.tag)["build"],
        "RillReleaseTag": args.tag,
        "RillSourceRevision": args.commit,
    }
    for key, value in expected.items():
        require(info.get(key) == value, f"Incorrect signed {key}")
    for binary in ("MacOS/Rill", "Helpers/rill", "Resources/protoc"):
        path = contents / binary
        require(path.is_file() and not path.is_symlink(), f"Missing {binary}")
        require(output("/usr/bin/lipo", "-archs", path) == ARCH, f"Wrong architecture in {binary}")
    verify_app_notices(ROOT, app)


@contextmanager
def mounted_app(path, args):
    require(path.is_file() and not path.is_symlink(), "Missing regular release image")
    require(0 < path.stat().st_size <= MAX_IMAGE, "Image outside the updater size limit")
    verify_signature(path, args.team, image=True)
    tool = "/usr/bin/hdiutil"
    run(tool, "verify", "-quiet", path)
    # Never recursively remove a mount if a detach fails.
    folder = Path(tempfile.mkdtemp(prefix="rill-stable-"))
    mount = folder / "volume"
    run(
        tool,
        "attach",
        "-quiet",
        "-readonly",
        "-nobrowse",
        "-noautoopen",
        "-mountpoint",
        mount,
        path,
    )
    try:
        app = mount / "Rill.app"
        verify_app(app, args)
        yield app
    finally:
        run(tool, "detach", "-quiet", mount)
        if mount.exists():
            mount.rmdir()
        folder.rmdir()


def inspect_image(path, args):
    with mounted_app(path, args):
        pass


def verify_download(args, images):
    """Verify the exact draft download on a clean Mac without signing credentials."""
    require(platform.machine() == ARCH, "Expected Apple silicon")
    require(re.fullmatch("[A-Z0-9]{10}", args.team), "Expected Apple team ID")
    require(re.fullmatch("[a-f0-9]{40}", args.commit), "Expected full source SHA")
    require(output("git", "rev-parse", "HEAD") == args.commit, "Unexpected source commit")
    image = args.image.resolve(strict=True)
    require(image.name == images[ARCH], "Unexpected disk image name")
    require(digest(image) == args.sha256, "Disk image digest mismatch")
    # No build products or cached bundles may provide resources for the relocated app.
    products = ROOT / ".build"
    products.mkdir()
    try:
        with mounted_app(image, args) as app:
            run(sys.executable, "scripts/verify-installed-app.py", app, products)
    finally:
        products.rmdir()


def records(image, args):
    sha = digest(image)
    metadata = {
        "file": image.name,
        "sha256": sha,
        "bytes": image.stat().st_size,
        "architecture": ARCH,
        "tag": args.tag,
        "sourceCommit": args.commit,
        "team": args.team,
        "inputs": {name: digest(ROOT / name) for name in SUPPORT},
    }
    return {
        image.with_suffix(".dmg.sha256"): f"{sha}  {image.name}\n",
        image.with_suffix(".dmg.provenance.json"): json.dumps(metadata, indent=2, sort_keys=True)
        + "\n",
    }


def build(args, images):
    require(
        all(os.environ.get(key) for key in ("RILL_SIGN_IDENTITY", "RILL_NOTARY_PROFILE")),
        "Set the Developer ID identity and existing notarytool profile names",
    )
    image = ROOT / "dist" / images[ARCH]
    target = image.parent / "stable" / args.tag / image.name
    for path in (
        image,
        image.with_suffix(".dmg.sha256"),
        target,
        image.parent / "Rill-notarization.zip",
    ):
        require(not os.path.lexists(path), f"Use a fresh build directory without {path.name}")
    gate(args)
    run(sys.executable, "scripts/check-docs.py")
    run(sys.executable, "scripts/refresh_docs.py", "--check-release")
    run(sys.executable, "scripts/security-audit.py")
    run("/bin/bash", "scripts/test.sh")
    run(sys.executable, "scripts/collect-dependency-notices.py", "--check")
    run("/bin/zsh", "scripts/package.sh", env=dict(os.environ, RILL_RELEASE_TAG=args.tag))
    # Bind the commit to the signed app, not just its sidecar.
    run(
        "/usr/bin/plutil",
        "-insert",
        "RillSourceRevision",
        "-string",
        args.commit,
        "dist/Rill.app/Contents/Info.plist",
    )
    gate(args)
    run("/bin/bash", "scripts/sign-and-notarize.sh", "stable", "--team", args.team)
    inspect_image(image, args)
    target.parent.mkdir(parents=True, exist_ok=True)
    with image.open("rb") as source, target.open("xb") as result:
        shutil.copyfileobj(source, result)
    require(digest(target) == digest(image), "Staged image changed")
    for path, data in records(target, args).items():
        with path.open("x") as stream:
            stream.write(data)
    print(f"Staged the verified Apple silicon image and sidecars in {target.parent}.")


def assets(args, images):
    image = args.assets / images[ARCH]
    inspect_image(image, args)
    files = [image]
    for path, data in records(image, args).items():
        require(
            path.is_file() and not path.is_symlink() and path.read_text() == data,
            f"Missing or changed {path.name}",
        )
        files.append(path)
    return files + [ROOT / name for name in SUPPORT]


def standalone_archive(args, images):
    """Take the CLI and completions solely from the verified, stapled image."""
    from cli_layout import assemble

    signing = runpy.run_path(str(ROOT / "scripts/developer-id.py"))
    profile = os.environ["RILL_NOTARY_PROFILE"]
    image = args.assets / images[ARCH]
    name = f"RillCLI-{args.tag[1:]}-{ARCH}"
    for suffix in (".zip", ".zip.sha256", ".provenance.json"):
        require(
            not os.path.lexists(args.assets / (name + suffix)),
            "Preserve existing CLI files and use a fresh assets directory",
        )
    with (
        mounted_app(image, args) as app,
        tempfile.TemporaryDirectory(prefix="Rill CLI release ") as temp,
    ):
        helper = app / "Contents/Helpers/rill"
        require(output(helper, "--version") == args.tag[1:], "Wrong bundled CLI version")
        stage = Path(temp)
        tree = stage / name
        assemble(ROOT, app / "Contents", tree, helper)
        archive = stage / (name + ".zip")
        run("/usr/bin/ditto", "-c", "-k", "--keepParent", tree, archive)
        extracted = stage / "unpacked"
        run("/usr/bin/ditto", "-x", "-k", archive, extracted)
        relocated = extracted / name
        verify_cli_notices(ROOT, relocated)
        for path in [
            relocated / "bin/rill",
            relocated / "Resources/protoc",
            *(relocated / "Frameworks").glob("*.dylib"),
        ]:
            require(path.is_file() and not path.is_symlink(), "Missing CLI executable")
            require(
                digest(path) == digest(tree / path.relative_to(relocated)),
                "CLI executable changed",
            )
            run(
                "/usr/bin/codesign",
                "--verify",
                "--strict",
                "--all-architectures",
                "-R=" + team_requirement(args.team),
                path,
            )
            run("/usr/bin/lipo", path, "-verify_arch", ARCH)
        require(
            json.loads(output(relocated / "bin/rill", "doctor", "--json"))["passed"],
            "CLI doctor failed",
        )
        run(
            sys.executable,
            "scripts/verify-cli-team.py",
            "--cli",
            relocated / "bin/rill",
        )
        submission = signing["notarize"](archive, profile)
        run(
            "/usr/bin/codesign",
            "--verify",
            "--strict",
            "--check-notarization",
            "-R=" + team_requirement(args.team),
            relocated / "bin/rill",
        )
        target = args.assets / archive.name
        with archive.open("rb") as source, target.open("xb") as destination:
            shutil.copyfileobj(source, destination)
        sha = digest(target)
        require(sha == digest(archive), "Staged CLI archive changed")
        record = {
            "artifact": target.name,
            "sourceCommit": args.commit,
            "dirtySource": False,
            "architecture": ARCH,
            "team": args.team,
            "tag": args.tag,
            "sha256": sha,
            "notarization": submission,
            "sourceImageSHA256": digest(image),
            "packageResolvedSHA256": digest(ROOT / "Package.resolved"),
            "noticesSHA256": digest(ROOT / "THIRD_PARTY_NOTICES.txt"),
        }
        files = [target]
        for path, text in [
            (target.with_suffix(".zip.sha256"), f"{sha}  {target.name}\n"),
            (target.with_suffix(".provenance.json"), json.dumps(record, indent=2) + "\n"),
        ]:
            with path.open("x") as stream:
                stream.write(text)
            files.append(path)
    return files


def check_draft(draft, args, checksums):
    require(
        draft["tag_name"] == args.tag
        and draft["target_commitish"] == args.commit
        and draft["draft"] is True
        and draft["prerelease"] is False,
        "Review the release state and exact target on GitHub",
    )
    require(len(draft["assets"]) == len(checksums), "Unexpected draft asset count")
    uploaded = {
        asset["name"]: asset["digest"] for asset in draft["assets"] if asset["state"] == "uploaded"
    }
    require(
        uploaded == {name: "sha256:" + sha for name, sha in checksums.items()},
        "Draft upload mismatch. Inspect all assets before publishing.",
    )


def draft(args, images):
    require(args.notes_file.read_text().strip(), "Supply reviewed release notes")
    gate(args)
    files = assets(args, images)
    if getattr(args, "include_cli_and_kit", False):
        files.extend(standalone_archive(args, images))
        run(sys.executable, "scripts/build-verification-kit.py")
        files.extend(
            ROOT / "dist" / name
            for name in ("Rill-Verification-Kit.zip", "Rill-Verification-Kit.zip.sha256")
        )
    checksums = {path.name: digest(path) for path in files}
    with tempfile.TemporaryDirectory(prefix="rill-manifest-") as folder:
        manifest = Path(folder) / "SHA256SUMS"
        manifest.write_text("".join(f"{sha}  {name}\n" for name, sha in sorted(checksums.items())))
        checksums[manifest.name] = digest(manifest)
        gate(args)
        run(
            "gh",
            "release",
            "create",
            args.tag,
            "--repo",
            "github.com/" + REPOSITORY,
            "--target",
            args.commit,
            "--draft",
            "--title",
            "Rill " + args.tag,
            "--notes-file",
            args.notes_file.resolve(),
            *[file.resolve() for file in files],
            manifest,
        )
        releases = json.loads(
            output(
                "gh", "api", "--hostname", "github.com", f"repos/{REPOSITORY}/releases?per_page=100"
            )
        )
        matches = [release for release in releases if release["tag_name"] == args.tag]
        require(len(matches) == 1, "Inspect the new GitHub draft manually")
        check_draft(matches[0], args, checksums)
        print(
            "Verified unpublished draft and asset digests. Owner review and publication are separate."
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    subcommands = parser.add_subparsers(dest="mode", required=True)
    for name in ("plan", "build", "draft", "verify-download"):
        sub = subcommands.add_parser(name, allow_abbrev=False)
        sub.add_argument("tag")
        if name != "plan":
            sub.add_argument("--commit", required=True)
            sub.add_argument("--team", required=True)
        if name == "verify-download":
            sub.add_argument("--image", type=Path, required=True)
            sub.add_argument("--sha256", required=True)
        if name == "build":
            sub.add_argument("--sign-and-notarize", action="store_true", required=True)
        if name == "draft":
            sub.add_argument(
                "--include-cli-and-kit",
                action="store_true",
                help="Submit the standalone CLI archive to Apple and include the verification kit",
            )
            sub.add_argument("--create-draft", action="store_true", required=True)
            sub.add_argument("--assets", type=Path, required=True)
            sub.add_argument("--notes-file", type=Path, required=True)
    args = parser.parse_args()
    details = plan(args.tag)
    if args.mode == "plan":
        print(json.dumps(details, indent=2))
    elif args.mode == "verify-download":
        verify_download(args, details["images"])
    elif args.mode == "build":
        build(args, details["images"])
    else:
        draft(args, details["images"])


if __name__ == "__main__":
    os.chdir(ROOT)
    main()
