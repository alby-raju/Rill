#!/bin/bash
# The default check never signs or uploads a build. See docs/RELEASE.md for setup.
set -euo pipefail
RILL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
exec python3 "$RILL_ROOT/scripts/developer-id.py" "$@"
