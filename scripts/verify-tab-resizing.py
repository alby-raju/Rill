#!/usr/bin/env python3
"""Exercise synthetic request/response tab changes in an isolated debug app."""

import argparse
import subprocess
from pathlib import Path

from preview_app import capture, preview_app

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--width", type=int, default=1440)
parser.add_argument("--height", type=int, default=920)
options = parser.parse_args()
if options.width < 1050 or options.height < 700:
    parser.error("Use at least the app's minimum content size: 1050 × 700")
ROOT = Path(__file__).resolve().parent.parent
subprocess.run(["swift", "build", "--product", "Rill"], cwd=ROOT, check=True)
products = Path(
    subprocess.check_output(["swift", "build", "--show-bin-path"], cwd=ROOT, text=True).strip()
)
with preview_app(products / "Rill") as app:
    for layout in ["vertical", "horizontal"]:
        expected = "RILL_TAB_RESIZE_OK orientation=" + layout + " cases=252"
        log, _ = capture(
            app,
            "response-resize",
            [
                "--ui-layout",
                layout,
                "--ui-width",
                str(options.width),
                "--ui-height",
                str(options.height),
            ],
            [expected, "RILL_RESPONSE_RESET_OK", "RILL_RESPONSE_INTERACTION_OK"],
        )
        for line in log.splitlines():
            if line.startswith("RILL_TAB_RESIZE_VIEWPORT"):
                print(line)
        print(expected)
        print("RILL_RESPONSE_RESET_OK orientation=" + layout)
        print("RILL_RESPONSE_INTERACTION_OK orientation=" + layout)
