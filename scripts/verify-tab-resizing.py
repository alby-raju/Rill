#!/usr/bin/env python3
"""Exercise synthetic sidebar and request/response layout changes in an isolated debug app."""

import argparse
import subprocess
from pathlib import Path

from preview_app import capture, preview_app

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--width", type=int, default=1440)
parser.add_argument("--height", type=int, default=920)
parser.add_argument(
    "--library-scale", action="store_true", help="Check opening and editing up to 10,000 requests"
)
parser.add_argument(
    "--motion-idle",
    action="store_true",
    help="Sample hidden and foreground CPU, wakeups and active tab changes",
)
options = parser.parse_args()
if options.width < 1050 or options.height < 700:
    parser.error("Use at least the app's minimum content size: 1050 × 700")
ROOT = Path(__file__).resolve().parent.parent
subprocess.run(["swift", "build", "--product", "Rill"], cwd=ROOT, check=True)
products = Path(
    subprocess.check_output(["swift", "build", "--show-bin-path"], cwd=ROOT, text=True).strip()
)
with preview_app(products / "Rill") as app:
    sidebar_markers = [
        "RILL_COLLECTION_ROW_OK",
        "RILL_REQUEST_RENAME_OK",
        "RILL_SIDEBAR_INDENT_OK",
        "RILL_BULK_ACTIONS_OK",
        "RILL_COLLECTION_DELETE_OK",
        "RILL_COLLECTION_ACTIONS_OK",
    ]
    window = [
        "--ui-width",
        str(options.width),
        "--ui-height",
        str(options.height),
        "--ui-appearance",
        "light" if options.width == 1050 else "dark",
        "--ui-button-audit",
        "yes",
    ]
    capture(app, "collection-actions", window, sidebar_markers)
    print(*sidebar_markers)

    def navigation(state, markers, extra=()):
        log, _ = capture(app, state, [*window, *extra], markers)
        for line in log.splitlines():
            if line.startswith(
                (
                    "RILL_SEARCH_",
                    "RILL_OPEN",
                    "RILL_CONTROL_READY",
                    "RILL_URL_READY",
                    "RILL_FIRST_EDIT",
                    "RILL_SIDEBAR_ROW_BUILDS",
                    "RILL_LIBRARY",
                    "RILL_IDLE",
                    "RILL_POWER",
                    "RILL_ACTIVE",
                    "RILL_EDITOR_READY",
                    "RILL_SWITCH_LAYOUT",
                )
            ):
                print(line)

    navigation(
        "search-shortcuts",
        [
            "RILL_SEARCH_INPUT_OK ⌘K",
            "RILL_SEARCH_INPUT_OK rail.search",
            "RILL_SEARCH_INPUT_OK toolbar.search",
            "RILL_SEARCH_INPUT_OK footer.search",
            "RILL_SEARCH_SHORTCUTS_OK",
        ],
    )
    if options.width >= 1440 and options.height >= 920:
        navigation("library-actions", ["RILL_LIBRARY_OK", "RILL_OPEN request", "RILL_OPEN unfiled"])
    if options.library_scale:
        for size in (50, 600, 5000, 10000):
            navigation(
                "library-scale",
                [
                    f"RILL_LIBRARY_SCALE_OK {size} requests",
                    "RILL_URL_READY",
                    "RILL_FIRST_EDIT",
                    "RILL_EDITOR_READY",
                    "RILL_SWITCH_LAYOUT",
                    "RILL_SIDEBAR_ROW_BUILDS",
                ],
                ["--ui-library-size", str(size)],
            )
    if options.motion_idle:
        navigation("motion-hidden", ["RILL_IDLE hidden", "RILL_POWER hidden"])
        navigation("motion-idle", ["RILL_IDLE collection", "RILL_IDLE editor", "RILL_ACTIVE"])
    for layout in ["vertical", "horizontal"]:
        expected = "RILL_TAB_RESIZE_OK orientation=" + layout + " cases=252"
        colors = "RILL_LAYOUT_COLORS_OK " + layout + " round-trip"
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
            [expected, colors, "RILL_RESPONSE_RESET_OK", "RILL_RESPONSE_INTERACTION_OK"],
        )
        for line in log.splitlines():
            if line.startswith("RILL_TAB_RESIZE_VIEWPORT"):
                print(line)
        print(expected)
        print(colors)
        print("RILL_RESPONSE_RESET_OK orientation=" + layout)
        print("RILL_RESPONSE_INTERACTION_OK orientation=" + layout)
