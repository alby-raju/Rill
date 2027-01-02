#!/usr/bin/env python3
"""Launch a relocated release app without access to SwiftPM's build-tree bundles."""

import os
import plistlib
import subprocess
import sys
import tempfile
import uuid
from pathlib import Path

from installed_mock import check_export
from package_notices import verify_app_notices
from preview_app import check_layout_diagnostics

app = Path(sys.argv[1]).absolute()
build_products = Path(sys.argv[2]).resolve()
root = Path(__file__).resolve().parent.parent
repository_build = root / ".build"
if not build_products.is_dir() or not build_products.is_relative_to(repository_build):
    raise SystemExit("Expected this checkout’s SwiftPM build-products directory")
verify_app_notices(root, app)
with (app / "Contents/Info.plist").open("rb") as stream:
    info = plistlib.load(stream)
if info.get("CFBundleIdentifier") != "app.rill.workbench":
    raise SystemExit("Expected a packaged Rill application")
with tempfile.TemporaryDirectory(prefix="rill-installed-smoke-") as temporary:
    relocated = Path(temporary) / "Relocated Rill.app"
    subprocess.run(["ditto", str(app), str(relocated)], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(relocated)], check=True)
    verify_app_notices(root, relocated)
    environment = os.environ.copy()
    for key in ["PACKAGE_RESOURCE_BUNDLE_PATH", "PACKAGE_RESOURCE_BUNDLE_URL"]:
        environment.pop(key, None)
    hidden = []
    try:
        # A relocation alone is insufficient: generated accessors can fall back
        # to an absolute build-machine path even when the installed copy is broken.
        for bundle in build_products.glob("*.bundle"):
            target = bundle.with_name(".rill-hidden-" + uuid.uuid4().hex)
            bundle.rename(target)
            hidden.append((bundle, target))

        def launch():
            stdout = Path(temporary) / "launch.stdout"
            stderr = Path(temporary) / "launch.stderr"
            stdout.unlink(missing_ok=True)
            stderr.unlink(missing_ok=True)
            # Finder launches via Launch Services. Executing the Mach-O directly
            # can enter AppKit's event loop without opening a SwiftUI window.
            result = subprocess.run(
                [
                    "/usr/bin/open",
                    "-n",
                    "-W",
                    "--stdout",
                    str(stdout),
                    "--stderr",
                    str(stderr),
                    str(relocated),
                    "--args",
                    # The disposable check must never restore a user's previous windows.
                    "-ApplePersistenceIgnoreState",
                    "YES",
                    "--verify-installation",
                ],
                cwd=temporary,
                env=environment,
                capture_output=True,
                text=True,
                timeout=60,
            )
            return subprocess.CompletedProcess(
                result.args,
                result.returncode,
                stdout.read_text() if stdout.exists() else "",
                stderr.read_text() if stderr.exists() else result.stderr,
            )

        result = launch()
        expected = (
            "RILL_INSTALLATION_OK version="
            + info["CFBundleShortVersionString"]
            + " build="
            + info["CFBundleVersion"]
        )
        if result.returncode != 0 or expected not in result.stdout:
            for line in result.stderr.splitlines():
                if line.startswith(
                    ("Rill installation verification failed:", "Benchmark state mismatch")
                ):
                    print(line[:256], file=sys.stderr)
            raise SystemExit(
                "Relocated app installation check failed; exit=" + str(result.returncode)
            )
        if "RILL_BENCHMARK_OK " not in result.stdout:
            raise SystemExit("Installed workbench measurements are missing.")
        if "RILL_SEARCH_STARTUP_OK home shortcut typing escape" not in result.stdout:
            raise SystemExit("Installed search did not open from Home on the first shortcut.")
        if "RILL_SEARCH_INPUT_OK shortcut overlay typing escape" not in result.stdout:
            raise SystemExit("Installed search did not confirm keyboard input and dismissal.")
        print(
            "PASS installed search on launch and in editor, first keystrokes, lost focus recovery and Escape"
        )
        check_layout_diagnostics(result.stderr, "Installed workbench")
        print(next(line for line in result.stdout.splitlines() if expected in line))
        check_export(relocated / "Contents/Helpers/rill", Path(temporary), result.stdout)
        help_files = list((relocated / "Contents/Resources").rglob("Help.json"))
        if not help_files:
            raise SystemExit("Packaged help input is missing")
        for help_file in help_files:
            help_file.unlink()
        subprocess.run(
            ["codesign", "--force", "--sign", "-", str(relocated)], check=True, capture_output=True
        )
        missing = launch()
        if (
            "Rill installation verification failed: bundled resources." not in missing.stderr
            or "RILL_INSTALLATION_OK" in missing.stdout
        ):
            raise SystemExit("Missing packaged help was incorrectly accepted")
        print("Missing-resource negative case rejected; build-tree fallbacks unavailable.")
    finally:
        for original, target in reversed(hidden):
            target.rename(original)
