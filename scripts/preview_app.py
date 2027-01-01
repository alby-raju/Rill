"""Run synthetic window tests through Launch Services in an isolated Debug app."""

import subprocess
import tempfile
from contextlib import contextmanager
from pathlib import Path

from package_paths import DEVELOPMENT


def check_layout_diagnostics(diagnostics, state):
    # AppKit can skip a layout pass yet still produce a snapshot and all success markers.
    for warning in (
        "reentrant operation in its NSTableView delegate",
        "NSHostingView is being laid out reentrantly",
        "Publishing changes from within view updates is not allowed",
    ):
        if warning in diagnostics:
            raise RuntimeError(f"{state} reported a layout warning — {warning}")


@contextmanager
def preview_app(executable):
    with tempfile.TemporaryDirectory(prefix="rill-ui-") as directory:
        app = Path(directory) / "Rill.app"
        subprocess.run(["/usr/bin/ditto", DEVELOPMENT / "Rill.app", app], check=True)
        subprocess.run(["/usr/bin/ditto", executable, app / "Contents/MacOS/Rill"], check=True)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", app], check=True)
        yield app


def capture(app, state, arguments, expected):
    # open -W waits for exit but cannot report the app's status. Require fresh evidence
    # for every case, even if an earlier run left a screenshot in the destination.
    with tempfile.TemporaryDirectory(dir=app.parent) as directory:
        folder = Path(directory)
        output, error, snapshot = (folder / name for name in ("stdout", "stderr", "view.png"))
        print("Checking", state, *arguments, flush=True)
        try:
            subprocess.run(
                [
                    "/usr/bin/open",
                    "-n",
                    "-W",
                    "--stdout",
                    output,
                    "--stderr",
                    error,
                    app,
                    "--args",
                    # Do not block synthetic checks on the normal app's restore prompt.
                    "-ApplePersistenceIgnoreState",
                    "YES",
                    "--ui-state",
                    state,
                    *arguments,
                    "--ui-snapshot",
                    snapshot,
                ],
                check=True,
                timeout=90,
            )
            log = output.read_text() if output.exists() else ""
            if (
                not all(marker in log for marker in expected)
                or not snapshot.is_file()
                or snapshot.stat().st_size <= 1000
            ):
                raise RuntimeError(f"Missing interaction evidence or snapshot for {state}")
            if error.is_file():
                check_layout_diagnostics(error.read_text(errors="replace"), state)
            return log, snapshot.read_bytes()
        except (subprocess.SubprocessError, RuntimeError):
            for path in (output, error):
                if path.exists():
                    print(path.read_text(errors="replace")[-8192:])
            raise
