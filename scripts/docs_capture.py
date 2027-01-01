"""Stage documentation PNGs from the Debug app's own window and isolated web fixtures."""

import os
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

# The dimensions are requests in points. WindowServer can clamp the window height.
NATIVE = {
    "account-sync.png": ("account-sync", "light", 1050, 750),
    "agent-chat.png": ("agent-chat", "dark", 1080, 750),
    "agent-collections-dark.png": ("agent-application", "dark", 1080, 750),
    "agent-environment-light.png": ("agent-app-actions", "light", 1050, 700),
    "agent-guide.png": ("agent-guide", "light", 1080, 750),
    "agent-transcript.png": ("agent-history-expanded", "dark", 1440, 920),
    "agent-review.png": ("agent-review", "dark", 1080, 750),
    "ai-agents.png": ("settings-agents", "dark", 1080, 750),
    "ai-bob.png": ("settings-bob", "dark", 1080, 750),
    "authentication-empty.png": ("authentication-empty", "dark", 1280, 820),
    "collection-dark.png": ("collection-home", "dark", 1050, 700),
    "collection-review.png": ("collection-review", "light", 1050, 740),
    "collection-runner.png": ("runner", "light", 1080, 790),
    "environment-editor.png": ("environment-editor", "light", 1050, 750),
    "graphql.png": ("graphql", "dark", 1050, 750),
    "home-returning.png": ("welcome-returning", "light", 1050, 700),
    "import-review.png": ("import-review", "dark", 1440, 920),
    "library-light.png": ("library-actions", "light", 1050, 700),
    "mock-routes.png": ("mock-routes", "dark", 1440, 920),
    "offline-guide-dark.png": ("offline-help", "dark", 1050, 790),
    "offline-guide.png": ("offline-help", "light", 1050, 790),
    "request-suggestion.png": ("request-suggestion", "dark", 1050, 750),
    "request-templates-dark.png": ("new-request", "dark", 1050, 750),
    "sample-failure-dark.png": ("welcome-failure", "dark", 1050, 700),
    "sample-passing-light.png": ("welcome-demo", "light", 1050, 700),
    "sidebar-selection.png": ("bulk-requests", "dark", 1440, 920),
    "welcome-dark.png": ("empty", "dark", 1050, 700),
    "welcome-light.png": ("empty", "light", 1050, 700),
    "workbench-dark.png": ("response-passed", "dark", 1440, 920),
    "workspace-tools.png": ("workspace-tools", "light", 1050, 780),
}
WEB = {"rill-web.png": "desktop.png", "rill-web-narrow.png": "mobile.png"}


def _run(root, command, env, timeout):
    try:
        return subprocess.run(
            command, cwd=root, env=env, check=True, timeout=timeout, capture_output=True, text=True
        ).stdout
    except subprocess.CalledProcessError as error:
        print((error.stdout + error.stderr)[-8192:], file=sys.stderr)
        raise


def _native(root, app, env, directory, names):
    pending = sorted(names)
    outputs = {}
    for attempt in range(5):
        if not pending:
            break
        if attempt:
            time.sleep(2**attempt)
        batch, pending = pending, []
        for name in batch:
            # WindowServer may reject one stream while other views still work.
            # Defer just that view and never reuse a failed process's output.
            home = directory / f"{attempt}-{name.removesuffix('.png')}"
            home.mkdir()
            preview = dict(env, HOME=str(home), CFFIXED_USER_HOME=str(home))
            path = home / name
            state, appearance, width, height = NATIVE[name]
            # A failed child-window stream can recur at precisely the same sheet
            # geometry. Retry at another supported height, retaining the requested
            # width and appearance. Only a successful fresh capture is accepted.
            if attempt and state in {"import-review", "environment-editor", "mock-routes"}:
                height = (810, 740, 846, 770)[attempt - 1]
            print(f"Capturing {name}", flush=True)
            try:
                _run(
                    root,
                    [
                        app,
                        "--ui-state",
                        state,
                        "--ui-appearance",
                        appearance,
                        "--ui-width",
                        str(width),
                        "--ui-height",
                        str(height),
                        "--ui-window-preview",
                        "yes",
                        "--ui-snapshot",
                        path,
                    ],
                    preview,
                    timeout=90,
                )
            except subprocess.CalledProcessError as error:
                if attempt == 4 or "SCStreamErrorDomain Code=-3811" not in error.stderr:
                    raise
                print(f"Deferring {name} after ScreenCaptureKit failed to start", file=sys.stderr)
                pending.append(name)
                continue
            _validate(name, path)
            outputs[name] = path
    return outputs


def _validate(name, path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size <= 1000:
        raise RuntimeError(f"Missing or incomplete screenshot for {name}")
    data = path.read_bytes()
    if not data.startswith(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR") or not data.endswith(
        b"\0\0\0\0IEND\xaeB`\x82"
    ):
        raise RuntimeError(f"Invalid PNG for {name}")
    width, height = struct.unpack_from(">II", data, 16)
    if name in NATIVE:
        expected = width == NATIVE[name][2] and height >= 700
    else:
        expected = (width, height) == (1440 if WEB[name] == "desktop.png" else 390, 825)
    if not expected:
        raise RuntimeError(f"Unexpected screenshot size for {name}: {width} × {height}")


def capture(root, names, target):
    """Write just the requested, verified images to an empty staging directory."""
    names = set(names)
    unknown = names - NATIVE.keys() - WEB.keys()
    if unknown:
        raise ValueError(f"Unknown screenshot names: {sorted(unknown)}")
    target.mkdir(parents=True, exist_ok=True)
    if any(target.iterdir()):
        raise ValueError("Screenshot staging directory must be empty")

    # Do not inherit Git credentials, provider keys, Node options or real workspace settings.
    allowed = ("HOME", "TMPDIR", "PATH", "DEVELOPER_DIR", "PLAYWRIGHT_BROWSERS_PATH")
    env = {key: os.environ[key] for key in allowed if key in os.environ}
    outputs = {}
    with tempfile.TemporaryDirectory(dir=target.resolve()) as tmp:
        directory = Path(tmp)
        if names & NATIVE.keys():
            xcode = "/Applications/Xcode.app/Contents/Developer"
            if Path(xcode).is_dir():
                env.setdefault("DEVELOPER_DIR", xcode)
            build = ["swift", "build", "--configuration", "debug"]
            _run(root, [*build, "--product", "Rill"], env, timeout=1800)
            binary = _run(root, [*build, "--show-bin-path"], env, timeout=60)
            app = Path(binary.strip()) / "Rill"
            outputs.update(_native(root, app, env, directory, names & NATIVE.keys()))
        if names & WEB.keys():
            print("Capturing Chromium previews", flush=True)
            web = dict(env, RILL_SHOTS=tmp, RILL_BROWSER="chromium")
            _run(root, ["node", "scripts/verify-web.mjs"], web, timeout=300)
            for name in sorted(names & WEB.keys()):
                outputs[name] = directory / WEB[name]
                _validate(name, outputs[name])
        for name, path in outputs.items():
            path.rename(target / name)
