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
destination = root / ("docs/images" if mode in ("--screenshots","--services") else "dist/ui-review")
destination.mkdir(parents=True, exist_ok=True)
states = [
    ("selector-layout-accessible", "dark", 1050),
    ("selector-environment-accessible", "light", 1440),
    ("selector-layout", "dark", 1050),
    ("selector-layout", "light", 1440),
    ("selector-environment", "dark", 1050),
    ("selector-environment", "light", 1440),
    ("account-sync", "light", 1050),
    ("request-suggestion", "dark", 1050),
    ("workspace-tools", "dark", 1050),
    ("authentication-profiles", "light", 1050),
    ("authentication-secrets", "light", 1050),
    ("tls-profiles", "light", 1050),
    ("control-sizes", "light", 1050),
    ("bulk-requests", "dark", 1050),
    ("environment-empty", "dark", 1440),
    ("environment-editor", "light", 1440),
    ("copy-request", "dark", 1440),
    ("collection-transfer", "dark", 1440),
    ("collections-expanded", "dark", 1050),
    ("collections-collapsed", "dark", 1050),
    ("move-request", "light", 1440),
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
    states = [("account-sync","light",1050), ("request-suggestion","dark",1050), ("environment-editor","light",1050)]
elif mode == "--selectors":
    states = [state for state in states if state[0].startswith("selector-")]
for state, theme, width in states:
    name = (
        {"response-passed": "workbench-dark", "empty": "welcome-light"}[state]
        if mode == "--screenshots"
        else state if mode=="--services" else f"{state}-{theme}"
    )
    target = destination / (name + ".png")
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
            "700" if state.startswith("selector-") else "750" if mode == "--services" else "920",
            *(["--ui-window-preview", "yes"] if mode in ("--screenshots","--services") else []),
            "--ui-snapshot",
            str(target),
        ],
        check=True,
        timeout=20,
    )
    assert target.stat().st_size > 1000
    print(target)
PY
