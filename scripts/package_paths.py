"""Keep ordinary local packages out of the archive of signed downloads."""

import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEVELOPMENT = ROOT / ".build/development"


def package_directory():
    # Explicit tagged release jobs use their own checkout and existing staging layout.
    return ROOT / "dist" if os.environ.get("RILL_RELEASE_TAG") else DEVELOPMENT


if __name__ == "__main__":
    print(package_directory())
