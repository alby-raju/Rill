#!/bin/bash
# Local WindowServer required. Synthetic data only; release builds ignore preview flags.
set -euo pipefail
RILL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$RILL_ROOT"
RILL_MODE="${1:-}"
if [[ "$RILL_MODE" != "" && "$RILL_MODE" != "--screenshots" && "$RILL_MODE" != "--selectors" && "$RILL_MODE" != "--services" ]]; then
  echo 'Usage: bash scripts/render-ui-previews.sh [--screenshots|--selectors|--services]' >&2
  exit 2
fi
swift build --product Rill
RILL_BIN="$(swift build --show-bin-path)/Rill"
python3 - "$RILL_BIN" "$RILL_ROOT" "$RILL_MODE" <<'PY'
import subprocess
import sys
from pathlib import Path

executable, root, mode = sys.argv[1], Path(sys.argv[2]), sys.argv[3]
destination = root / ("docs/images" if mode in ("--screenshots","--services") else ".build/ui-review")
destination.mkdir(parents=True, exist_ok=True)
states = [
    ("selector-layout-accessible", "dark", 1050),
    ("selector-environment-accessible", "light", 1440),
    ("selector-layout", "dark", 1050),
    ("selector-layout", "light", 1440),
    ("selector-environment", "dark", 1050),
    ("selector-environment", "light", 1440),
    ("account-sync", "light", 1050),
    ("agent-chat", "dark", 1080),
    ("agent-expanded", "light", 1080),
    ("agent-answer", "dark", 1080),
    ("agent-edit", "light", 1080),
    ("agent-attach", "dark", 1080),
    ("agent-server", "light", 1080),
    ("agent-review", "dark", 1080),
    ("agent-results", "light", 1080),
    ("settings-agents", "dark", 1080),
    ("settings-bob", "dark", 1080),
    ("request-suggestion", "dark", 1050),
    ("workspace-tools", "dark", 1050),
    ("authentication-profiles", "light", 1050),
    ("authentication-secrets", "light", 1050),
    ("tls-profiles", "light", 1050),
    ("control-sizes", "light", 1050),
    ("control-clicks", "dark", 1440),
    ("payload-zoom", "dark", 1440),
    ("graphql-zoom", "dark", 1512),
    ("agent-thinking", "dark", 1050),
    ("rail-actions", "dark", 1440),
    ("rail-actions", "light", 1050),
    ("checks-preview", "dark", 1440),
    ("checks-preview", "light", 1050),
    ("response-copy", "dark", 1440),
    ("response-find", "dark", 1440),
    ("response-find", "light", 1050),
    ("method-colors", "dark", 1440),
    ("method-colors", "light", 1050),
    ("tls-dropdown", "dark", 1440),
    ("collection-actions", "dark", 1050),
    ("dropdown-edge", "dark", 1050),
    ("new-request", "light", 1050),
    ("delete-saved", "dark", 1440),
    ("delete-long", "light", 1050),
    ("edit-collection", "dark", 1050),
    ("workspace-library", "dark", 1050),
    ("library-actions", "light", 1050),
    ("library-actions", "dark", 1440),
    ("collection-overview", "light", 1050),
    ("collection-home", "light", 1050),
    ("collection-chat", "dark", 1050),
    ("collection-review", "light", 1440),
    ("collection-actions-ai", "dark", 1440),
    ("collection-empty", "dark", 1050),
    ("find-request", "light", 1050),
    ("command-import", "dark", 1050),
    ("command-export", "light", 1050),
    ("complete-request", "dark", 1050),
    ("session-history", "light", 1050),
    ("cookies", "dark", 1050),
    ("mock-routes", "dark", 1050),
    ("runner", "light", 1050),
    ("live-streams", "dark", 1050),
    ("grpc", "light", 1050),
    ("brokers", "dark", 1050),
    ("kafka", "light", 1050),
    ("integrations", "dark", 1050),
    ("offline-help", "light", 1050),
    ("updates", "dark", 1050),
    ("appearance-switch", "dark", 1050),
    ("auth-collection", "dark", 1440),
    ("api-schema", "dark", 1440),
    ("settings-general", "dark", 1050),
    ("settings-limits", "light", 1050),
    ("settings-snapshots", "dark", 1050),
    ("path-parameters", "dark", 1440),
    ("form", "light", 1050),
    ("graphql", "dark", 1050),
    ("bulk-requests", "dark", 1050),
    ("environment-empty", "dark", 1440),
    ("environment-editor", "light", 1440),
    ("copy-request", "dark", 1440),
    ("collection-transfer", "dark", 1440),
    ("collections-expanded", "dark", 1050),
    ("collections-collapsed", "dark", 1050),
    ("move-request", "light", 1440),
    ("close-drafts", "dark", 1050),
    ("close-drafts", "light", 1440),
    ("welcome-returning", "light", 1050),
    ("welcome-returning", "dark", 1440),
    ("welcome-demo", "light", 1050),
    ("welcome-failure", "dark", 1440),
    ("about", "light", 1050),
    ("about", "dark", 1050),
    ("empty", "dark", 1440),
    ("empty", "light", 1050),
    ("blank", "light", 1050),
    ("body", "dark", 1440),
    ("auth", "dark", 1440),
    ("workflow", "light", 1050),
    ("loading", "dark", 1440),
    ("intro", "light", 1050),
    ("response-failed", "dark", 1440),
    ("response-passed", "light", 1050),
    ("response-unchecked", "dark", 1050),
    ("tabs-close", "dark", 1440),
    ("tabs-menu-close", "dark", 1440),
]
if mode == "--screenshots":
    states = [("response-passed", "dark", 1440), ("empty", "light", 1050)]
elif mode == "--services":
    states = [
        ("agent-chat", "dark", 1080),
        ("agent-review", "dark", 1080),
        ("settings-agents", "dark", 1080),
        ("settings-bob", "dark", 1080),
        ("account-sync", "light", 1050),
        ("request-suggestion", "dark", 1050),
        ("environment-editor", "light", 1050),
    ]
elif mode == "--selectors":
    sys.path.insert(0, str(root / "scripts"))
    from preview_app import capture, preview_app

    # A bare executable can start with activation prohibited on hosted Macs.
    # Use the same app launch path as the split-pane checks for keyboard focus.
    with preview_app(executable) as app:
        for state, theme, width in states:
            if not state.startswith("selector-"):
                continue
            log, png = capture(
                app, state,
                ["--ui-appearance", theme, "--ui-width", str(width), "--ui-height", "700"],
                [f"RILL_SELECTOR_CONTAINED state={state} ", f"RILL_SELECTOR_INTERACTIONS_OK state={state}\n"],
            )
            (destination / f"{state}-{theme}.png").write_bytes(png)
            print(log)
    sys.exit(0)
for state, theme, width in states:
    name = (
        {"response-passed": "workbench-dark", "empty": "welcome-light"}[state]
        if mode == "--screenshots"
        else {"settings-agents": "ai-agents", "settings-bob": "ai-bob"}.get(state, state)
        if mode == "--services"
        else f"{state}-{theme}"
    )
    target = destination / (name + ".png")
    compact = state.startswith("selector-") or (
        width == 1050 and (
            state.startswith("welcome-") or state in (
                "library-actions", "workspace-library", "collection-home", "collection-chat", "collection-empty"
            )
        )
    )
    subprocess.run(
        [
            executable,
            "--ui-state",
            state,
            "--ui-appearance",
            theme,
            "--ui-width",
            str(width),
            "--ui-height",
            "700" if compact else "750" if mode == "--services" else "920",
            *(["--ui-layout", "horizontal"] if state in ("form", "payload-zoom", "graphql-zoom", "response-find") else []),
            *(["--ui-layout", "vertical"] if state in ("control-clicks","auth-collection") else []),
            *(["--ui-layout", "horizontal" if width == 1050 else "vertical"] if state in ("checks-preview", "rail-actions") else []),
            *(
                ["--ui-window-preview", "yes"]
                if mode in ("--screenshots", "--services")
                or state in ("collection-chat", "collection-review", "collection-actions-ai", "graphql-zoom")
                or state.startswith(("agent-", "settings-", "close-drafts", "delete-", "save-"))
                else []
            ),
            "--ui-snapshot",
            str(target),
        ],
        check=True,
        timeout=20,
    )
    assert target.stat().st_size > 1000
    print(target)
PY
