#!/usr/bin/env python3
"""Set up a signing Mac, or sign and notarize Rill without publishing it."""

import argparse
import hashlib
import ipaddress
import json
import os
import platform
import plistlib
import re
import socket
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
DEVELOPMENT = ROOT / ".build/development"
XCRUN = "/usr/bin/xcrun"
CODESIGN = "/usr/bin/codesign"
HDIUTIL = "/usr/bin/hdiutil"


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def select_identity(listing, requested=None, team=None):
    identities = set()
    for line in listing.splitlines():
        match = re.fullmatch(
            r'\s*\d+\)\s+([a-fA-F0-9]{40})\s+"(Developer ID Application: .+ \(([A-Z0-9]{10})\))"\s*',
            line,
        )
        if not match:
            continue
        fingerprint, name, owner = match.groups()
        if requested and requested != name and requested.upper() != fingerprint.upper():
            continue
        if not team or owner == team:
            identities.add((fingerprint.upper(), owner))
    if not identities:
        raise ValueError(
            "No matching Developer ID Application identity with a private key. "
            "In Xcode > Settings > Accounts, select the enrolled team, then "
            "Manage Certificates > + > Developer ID Application. See docs/RELEASE.md."
        )
    if len(identities) != 1:
        raise ValueError(
            "Multiple Developer ID Application identities. Set RILL_SIGN_IDENTITY to the "
            "desired fingerprint from security find-identity -v -p codesigning."
        )
    return identities.pop()


def preflight(mode, team):
    identity, team = select_identity(
        output("/usr/bin/security", "find-identity", "-v", "-p", "codesigning"),
        os.getenv("RILL_SIGN_IDENTITY"),
        team,
    )
    for tool in ("notarytool", "stapler"):
        output(XCRUN, "--find", tool)
    profile = os.getenv("RILL_NOTARY_PROFILE") or "Rill-" + team
    print(f"Developer ID Application team {team}, signing identity ending {identity[-8:]}")
    if mode == "setup":
        print(
            "Use an app-specific password from https://account.apple.com/ at Apple's secure prompt."
        )
        account = input("Apple Account email for notarization: ").strip()
        if not account:
            raise ValueError("An Apple Account is required for setup.")
        # Only Apple's interactive prompt reads the password. No secrets in argv or logs.
        run(
            XCRUN,
            "notarytool",
            "store-credentials",
            profile,
            "--apple-id",
            account,
            "--team-id",
            team,
            "--validate",
        )
    else:
        try:
            run(
                XCRUN,
                "notarytool",
                "history",
                "--keychain-profile",
                profile,
                stdout=subprocess.DEVNULL,
            )
        except subprocess.CalledProcessError:
            raise ValueError(
                "Could not verify the notary profile. Check connectivity and run "
                "bash scripts/sign-and-notarize.sh setup on this Mac if needed."
            ) from None
    print(f"Notarization profile {profile} validated.")
    return identity, team, profile


def notarize(path, profile):
    try:
        response = output(
            XCRUN,
            "notarytool",
            "submit",
            path,
            "--keychain-profile",
            profile,
            "--wait",
            "--output-format",
            "json",
        )
    except subprocess.CalledProcessError as error:
        # A rejection can include a useful submission ID even with a failing exit code.
        if error.stdout:
            print(error.stdout, file=sys.stderr)
        raise
    result = json.loads(response)
    submission = result.get("id")
    if result.get("status") != "Accepted" or not submission:
        raise ValueError(
            f"Apple did not accept {path.name}. Submission {submission}, status "
            f"{result.get('status')}. Inspect the submission with xcrun notarytool log."
        )
    print(f"Accepted {path.name}, submission {submission}", flush=True)
    return submission


def require_signature(path, team, *, image=False):
    # Verify the certificate chain and team rather than trusting its Keychain label.
    requirement = (
        "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
        "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists "
        f'and certificate leaf[subject.OU] = "{team}"'
    )
    if not image:
        requirement += ' and identifier "app.rill.workbench"'
        run(CODESIGN, "--verify", "--strict", "--deep", "--all-architectures", path)
    run(CODESIGN, "--verify", "--strict", "--all-architectures", "-R=" + requirement, path)


def assess(path, *, image=False):
    run(XCRUN, "stapler", "validate", path)
    context = ["open", "--context", "context:primary-signature"] if image else ["execute"]
    run("/usr/sbin/spctl", "--assess", "--verbose", "--type", *context, path)


def sign_with_timestamp(path, identity, *, image=False):
    """Keep secure timestamping mandatory even if the default route times out."""
    flags = () if image else ("--options", "runtime")

    def sign(timestamp):
        try:
            run(
                CODESIGN,
                "--force",
                *flags,
                timestamp,
                "--sign",
                identity,
                path,
                stderr=subprocess.PIPE,
                text=True,
            )
            return True
        except subprocess.CalledProcessError as error:
            if "A timestamp was expected but was not found" in (error.stderr or ""):
                return False
            print(error.stderr or "Code signing failed", file=sys.stderr)
            raise

    if sign("--timestamp"):
        return

    # Use only current public IPv4 results in Apple's address range. codesign
    # validates the timestamp token. Never fall back to an unsigned timestamp.
    results = socket.getaddrinfo("timestamp.apple.com", 80, socket.AF_INET, socket.SOCK_STREAM)
    addresses = dict.fromkeys(ipaddress.IPv4Address(item[4][0]) for item in results)
    apple = ipaddress.IPv4Network("17.0.0.0/8")
    eligible = [ip for ip in addresses if ip.is_global and ip in apple]
    for address in eligible[:3]:
        print(f"Retrying Apple timestamp for {path.name} over IPv4", flush=True)
        if sign(f"--timestamp=http://{address}/ts01"):
            return
    raise ValueError(f"Apple did not timestamp {path.name}. Signing stopped.")


def sign_app(app, identity, team):
    contents = app / "Contents"
    helpers = [contents / "Helpers/rill", contents / "Resources/protoc"]
    executables = [contents / "MacOS/Rill", *helpers]
    libraries = sorted((contents / "Frameworks").glob("*.dylib"))
    for binary in [*executables, *libraries]:
        if not binary.is_file() or binary.resolve() != binary:
            raise ValueError(f"Missing or unsafe bundled executable {binary.name}")
    for binary in executables:
        if output("/usr/bin/lipo", "-archs", binary) != "arm64":
            raise ValueError(f"Expected an arm64 executable at {binary}")
    for item in [*libraries, *helpers, app]:
        sign_with_timestamp(item, identity)
    require_signature(app, team)


def verify_preview(image, team, info):
    run(HDIUTIL, "verify", "-quiet", image)
    # Keep the mount outside the auto-cleaned staging directory if detach fails.
    folder = Path(tempfile.mkdtemp(prefix="rill-verify-"))
    mount = folder / "volume"
    run(
        HDIUTIL,
        "attach",
        "-readonly",
        "-quiet",
        "-nobrowse",
        "-noautoopen",
        "-mountpoint",
        mount,
        image,
    )
    try:
        app = mount / "Rill.app"
        require_signature(app, team)
        assess(app)
        if plistlib.loads((app / "Contents/Info.plist").read_bytes()) != info:
            raise ValueError("Unexpected app metadata on the mounted disk image.")
    finally:
        run(HDIUTIL, "detach", "-quiet", mount)
        if mount.exists():
            mount.rmdir()
        folder.rmdir()


def sign_package(mode, identity, team, profile):
    preview = mode == "preview"
    commit = output("git", "rev-parse", "HEAD")
    if preview:
        dirty = bool(output("git", "status", "--porcelain"))
        # Never borrow a stable release tag or sign a stale application.
        env = os.environ.copy()
        env.pop("RILL_RELEASE_TAG", None)
        run("/bin/zsh", "scripts/package.sh", env=env)
        if output("git", "rev-parse", "HEAD") != commit:
            raise ValueError("Source commit changed during packaging. Rebuild before signing.")
        dirty = dirty or bool(output("git", "status", "--porcelain"))
    source = (DEVELOPMENT if preview else DIST) / "Rill.app"
    if not source.is_dir() or source.is_symlink():
        raise ValueError("Expected the packaged Rill.app.")
    info = plistlib.loads((source / "Contents/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    if info.get("CFBundleIdentifier") != "app.rill.workbench" or not re.fullmatch(
        r"\d+\.\d+\.\d+", version
    ):
        raise ValueError("Unexpected Rill package metadata.")
    if preview:
        if "RillReleaseTag" in info:
            raise ValueError("A preview cannot carry a stable release tag.")
        info["RillSourceRevision"] = commit
    elif info.get("RillReleaseTag") != "v" + version or info.get("RillSourceRevision") != commit:
        raise ValueError("Use the stable release workflow to prepare the exact tagged build.")
    name = f"Rill-{version}-arm64" + ("-preview" if preview else "") + ".dmg"
    target = DIST / "developer-id" / commit[:12] if preview else DIST
    if (preview and target.exists()) or os.path.lexists(target / name):
        raise ValueError(f"Output already exists in {target}. Preserve it before rebuilding.")
    DIST.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=DIST, prefix=".rill-signed-") as temp:
        stage = Path(temp)
        payload = stage / "payload"
        payload.mkdir()
        app = payload / "Rill.app"
        run("/usr/bin/ditto", source, app)
        if preview:
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        sign_app(app, identity, team)
        archive = stage / "Rill.zip"
        run("/usr/bin/ditto", "-c", "-k", "--keepParent", app, archive)
        app_id = notarize(archive, profile)
        run(XCRUN, "stapler", "staple", app)
        assess(app)
        (payload / "Applications").symlink_to("/Applications")
        image = stage / name
        run(
            HDIUTIL,
            "create",
            "-quiet",
            "-format",
            "UDZO",
            "-volname",
            "Rill",
            "-srcfolder",
            payload,
            image,
        )
        sign_with_timestamp(image, identity, image=True)
        require_signature(image, team, image=True)
        disk_id = notarize(image, profile)
        run(XCRUN, "stapler", "staple", image)
        assess(image, image=True)
        if preview:
            verify_preview(image, team, info)
            checksum = output("/usr/bin/shasum", "-a", "256", image).split()[0]
            record = {
                "file": name,
                "sha256": checksum,
                "bytes": image.stat().st_size,
                "architecture": "arm64",
                "sourceCommit": commit,
                "team": team,
                "dirtySource": dirty,
                "appSubmission": app_id,
                "imageSubmission": disk_id,
                "inputs": {
                    file: hashlib.sha256((ROOT / file).read_bytes()).hexdigest()
                    for file in ("Package.resolved", "THIRD_PARTY_NOTICES.txt", "LICENSE")
                },
            }
            # Only put verified outputs in the preview directory.
            ready = stage / "verified"
            ready.mkdir()
            (ready / (name + ".sha256")).write_text(f"{checksum}  {name}\n")
            (ready / (name + ".provenance.json")).write_text(json.dumps(record, indent=2) + "\n")
            image.rename(ready / name)
            app.rename(ready / "Rill.app")
            target.parent.mkdir(exist_ok=True)
            ready.rename(target)
        else:
            # The stable workflow independently mounts the image and builds both sidecars.
            image.rename(target / name)
    print(f"Signed and notarized {target / name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument(
        "mode", nargs="?", default="check", choices=("setup", "check", "preview", "stable")
    )
    parser.add_argument("--team", help="Restrict signing to this Apple team ID")
    args = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.error("Use an Apple silicon Mac for signing and notarization.")
    if args.mode == "stable" and not args.team:
        parser.error("Run scripts/stable-release.py build with the reviewed team ID.")
    credentials = preflight(args.mode, args.team)
    if args.mode in ("preview", "stable"):
        sign_package(args.mode, *credentials)


if __name__ == "__main__":
    os.chdir(ROOT)
    try:
        main()
    except (ValueError, OSError, EOFError, subprocess.CalledProcessError) as error:
        if isinstance(error, subprocess.CalledProcessError):
            sys.exit(f"{error.cmd[0]} failed with exit code {error.returncode}.")
        sys.exit(str(error))
