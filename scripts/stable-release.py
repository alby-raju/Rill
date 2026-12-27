#!/usr/bin/env python3
"""Prepare signed updater images and an unpublished stable draft on owner-operated Macs."""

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

ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = "alby-raju/Rill"
ARCHES = ("arm64", "x86_64")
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
        "images": {arch: f"Rill-{version}-{arch}.dmg" for arch in ARCHES},
    }


def gate(args):
    require(platform.system() == "Darwin", "Use a macOS release host")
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


def verify_app(app, args, arch):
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
        require(output("/usr/bin/lipo", "-archs", path) == arch, f"Wrong architecture in {binary}")
    for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
        require(digest(contents / "Resources" / name) == digest(ROOT / name), f"Stale {name}")


@contextmanager
def mounted_app(path, args, arch):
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
        verify_app(app, args, arch)
        yield app
    finally:
        run(tool, "detach", "-quiet", mount)
        if mount.exists():
            mount.rmdir()
        folder.rmdir()


def inspect_image(path, args, arch):
    with mounted_app(path, args, arch):
        pass


def records(image, args, arch):
    sha = digest(image)
    metadata = {
        "file": image.name,
        "sha256": sha,
        "bytes": image.stat().st_size,
        "architecture": arch,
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
    intel_run = getattr(args, "intel_run", None)
    arch = "x86_64" if intel_run is not None else platform.machine()
    require(arch in images, "Expected an Apple Silicon or Intel build host")
    require(
        all(os.environ.get(key) for key in ("RILL_SIGN_IDENTITY", "RILL_NOTARY_PROFILE")),
        "Set the Developer ID identity and existing notarytool profile names",
    )
    image = ROOT / "dist" / images[arch]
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
    run(sys.executable, "scripts/security-audit.py")
    run("/bin/bash", "scripts/test.sh")
    run(sys.executable, "scripts/collect-dependency-notices.py", "--check")
    if intel_run is None:
        run("/bin/zsh", "scripts/package.sh", env=dict(os.environ, RILL_RELEASE_TAG=args.tag))
    else:
        # The Intel runner has executed all tests on the other architecture. Only
        # the owner's Mac can access the signing key. Never run transferred code.
        from stage_intel import stage_intel

        app = ROOT / "dist/Rill.app"
        stage_intel(intel_run, args.commit, args.tag[1:], plan(args.tag)["build"], app)
        run(
            "/usr/bin/plutil",
            "-insert",
            "RillReleaseTag",
            "-string",
            args.tag,
            app / "Contents/Info.plist",
        )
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
    inspect_image(image, args, arch)
    target.parent.mkdir(parents=True, exist_ok=True)
    with image.open("rb") as source, target.open("xb") as result:
        shutil.copyfileobj(source, result)
    require(digest(target) == digest(image), "Staged image changed")
    for path, data in records(target, args, arch).items():
        with path.open("x") as stream:
            stream.write(data)
    print(f"Transfer {target.parent} to the draft host via a trusted channel.")


def assets(args, images):
    files = []
    for arch, filename in images.items():
        image = args.assets / filename
        inspect_image(image, args, arch)
        files.append(image)
        for path, data in records(image, args, arch).items():
            require(
                path.is_file() and not path.is_symlink() and path.read_text() == data,
                f"Missing or changed {path.name}",
            )
            files.append(path)
    return files + [ROOT / name for name in SUPPORT]


def standalone_archives(args, images):
    """Take code solely from the verified, stapled images. Use native completions for both."""
    from cli_layout import assemble

    signing = runpy.run_path(str(ROOT / "scripts/developer-id.py"))
    profile = os.environ["RILL_NOTARY_PROFILE"]
    host = platform.machine()
    files = []
    for arch in images:
        base = args.assets / f"RillCLI-{args.tag[1:]}-{arch}"
        for suffix in (".zip", ".zip.sha256", ".provenance.json"):
            require(
                not os.path.lexists(str(base) + suffix),
                "Preserve existing CLI files and use a fresh assets directory",
            )
    # Keep the native helper available while assembling both layouts.
    with mounted_app(args.assets / images[host], args, host) as native:
        helper = native / "Contents/Helpers/rill"
        require(output(helper, "--version") == args.tag[1:], "Wrong bundled CLI version")
        for arch, filename in images.items():
            name = f"RillCLI-{args.tag[1:]}-{arch}"
            with tempfile.TemporaryDirectory(prefix="Rill CLI release ") as temp:
                stage = Path(temp)
                tree = stage / name
                if arch == host:
                    assemble(ROOT, native / "Contents", tree, helper)
                else:
                    with mounted_app(args.assets / filename, args, arch) as other:
                        assemble(ROOT, other / "Contents", tree, helper)
                archive = stage / (name + ".zip")
                run("/usr/bin/ditto", "-c", "-k", "--keepParent", tree, archive)
                extracted = stage / "unpacked"
                run("/usr/bin/ditto", "-x", "-k", archive, extracted)
                relocated = extracted / name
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
                    run("/usr/bin/lipo", path, "-verify_arch", arch)
                if arch == host:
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
                    "architecture": arch,
                    "team": args.team,
                    "tag": args.tag,
                    "sha256": sha,
                    "notarization": submission,
                    "sourceImageSHA256": digest(args.assets / filename),
                    "packageResolvedSHA256": digest(ROOT / "Package.resolved"),
                    "noticesSHA256": digest(ROOT / "THIRD_PARTY_NOTICES.txt"),
                }
                files.append(target)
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
        files.extend(standalone_archives(args, images))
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
    for name in ("plan", "build", "draft"):
        sub = subcommands.add_parser(name, allow_abbrev=False)
        sub.add_argument("tag")
        if name != "plan":
            sub.add_argument("--commit", required=True)
            sub.add_argument("--team", required=True)
        if name == "build":
            sub.add_argument("--sign-and-notarize", action="store_true", required=True)
            sub.add_argument(
                "--intel-run",
                type=int,
                help="Stage the verified Intel build from this release-tier Swift CI run",
            )
        if name == "draft":
            sub.add_argument(
                "--include-cli-and-kit",
                action="store_true",
                help="Submit both standalone CLI archives to Apple and include the verification kit",
            )
            sub.add_argument("--create-draft", action="store_true", required=True)
            sub.add_argument("--assets", type=Path, required=True)
            sub.add_argument("--notes-file", type=Path, required=True)
    args = parser.parse_args()
    details = plan(args.tag)
    if args.mode == "plan":
        print(json.dumps(details, indent=2))
    elif args.mode == "build":
        build(args, details["images"])
    else:
        draft(args, details["images"])


if __name__ == "__main__":
    os.chdir(ROOT)
    main()
