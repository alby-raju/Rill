"""Refresh Rill's source-backed documentation and selected synthetic previews."""

import argparse
import hashlib
import json
import re
import subprocess
import tempfile
from pathlib import Path

import docs_capture
import docs_release
import docs_text
import handbook

ROOT = Path(__file__).resolve().parents[1]
ALL = set(docs_capture.NATIVE) | set(docs_capture.WEB)

# Narrow the common cases. Shared components and unrecognized desktop changes
# deliberately recapture all Mac views, including both appearances.
HELP = {"offline-guide.png", "offline-guide-dark.png", "agent-guide.png"}
HOME = {"welcome-light.png", "welcome-dark.png", "home-returning.png"}
SAMPLE = {"sample-passing-light.png", "sample-failure-dark.png"}
CHAT = {name for name in docs_capture.NATIVE if name.startswith("agent-")} | {
    "collection-review.png"
}
INFERENCE = CHAT | {"ai-agents.png", "ai-bob.png", "request-suggestion.png"}
VIEWS = {
    "Resources/Help.json": HELP,
    "Tools/OfflineHelpView.swift": HELP,
    "Workspace/WelcomeView.swift": HOME,
    "Workspace/WelcomeIllustration.swift": HOME,
    "App/WelcomePreview.swift": HOME | SAMPLE,
    "Tools/RunnerView.swift": {"collection-runner.png"},
    "Tools/WorkspaceToolsView.swift": {"workspace-tools.png"},
    "Tools/MockWorkbenchView.swift": {"mock-routes.png"},
    "Tools/AccountSyncView.swift": {"account-sync.png"},
    "Tools/RequestSuggestionView.swift": {"request-suggestion.png"},
    "Tools/AgentChatView.swift": CHAT,
    "Tools/ChatDisclosureView.swift": CHAT,
    "Tools/ChatHistoryView.swift": CHAT,
    "Tools/ChatTurnView.swift": CHAT,
    "Workspace/ChatAPI.swift": INFERENCE,
    "Workspace/ChatProviderPanel.swift": INFERENCE,
    "Tools/AgentResultsView.swift": CHAT,
    "Workspace/AgentSettingsView.swift": {"ai-agents.png", "ai-bob.png"},
    "Workspace/ImportReview.swift": {"import-review.png"},
    "Workspace/NewRequestSheet.swift": {"request-templates-dark.png"},
    "Workspace/EnvironmentEditor.swift": {"environment-editor.png"},
    "Workspace/EnvironmentTable.swift": {"environment-editor.png"},
    "Requests/GraphQLComposer.swift": {"graphql.png"},
}


def changed_paths(base):
    if not re.fullmatch("[0-9a-f]{40}", base):
        raise ValueError("--since requires a full Git commit ID")
    # Include both sides of renames and local tracked edits (e.g. revised Help).
    paths = subprocess.check_output(
        ["git", "diff", "--no-renames", "--name-only", "-z", base, "--"],
        cwd=ROOT,
        timeout=30,
    )
    return sorted(path.decode() for path in paths.split(b"\0") if path)


def screenshots(paths):
    names = set()
    for path in paths:
        if path.startswith("Sources/Rill/"):
            names.update(VIEWS.get(path.removeprefix("Sources/Rill/"), docs_capture.NATIVE))
        elif path.startswith(("Sources/RillIntelligence/", "Sources/RillProviders/")):
            names.update(INFERENCE)
        elif path.startswith("web/") or path in {
            "scripts/verify-web.mjs",
            "scripts/sync_service.py",
        }:
            names.update(docs_capture.WEB)
        elif path in {docs_text.VERSION, "Sources/RillCore/HTTP/RequestEngine.swift"}:
            # The request preview shows the versioned User-Agent, even under sheets.
            names.update(
                {
                    "request-templates-dark.png",
                    "graphql.png",
                    "agent-chat.png",
                    "agent-review.png",
                    "workbench-dark.png",
                }
            )
        elif path in {"Package.swift", "Package.resolved"}:
            names.update(docs_capture.NATIVE)
        elif path == "scripts/docs_capture.py":
            names.update(ALL)
    return names


def release_inputs():
    """Fingerprint tracked inputs, including edits made during local release prep."""
    paths = subprocess.check_output(
        [
            "git",
            "ls-files",
            "-z",
            "--",
            "Sources",
            "web",
            "Package.swift",
            "Package.resolved",
            "scripts/docs_capture.py",
            "scripts/verify-web.mjs",
            "scripts/sync_service.py",
        ],
        cwd=ROOT,
        timeout=30,
    )
    files = {key: hashlib.sha256() for key in ALL | {"source"}}
    for raw in sorted(filter(None, paths.split(b"\0"))):
        name = raw.decode()
        entry = raw + b"\0" + hashlib.sha256((ROOT / name).read_bytes()).digest()
        for key in screenshots([name]) | {"source"}:
            files[key].update(entry)
    return {key: digest.hexdigest() for key, digest in files.items()}


def release_changes(pages):
    # Record the inputs alongside the guides only after capture succeeds. Avoid
    # comparing regenerated pixels, which include changing ports and timestamps.
    record = ROOT / "docs/preview-inputs.json"
    previous = json.loads(record.read_bytes()) if record.exists() else {}
    current = release_inputs()
    if previous != current:
        pages[record] = (json.dumps(current, indent=2, sort_keys=True) + "\n").encode()
    return {
        name
        for name in ALL
        if previous.get(name) != current[name] or not (ROOT / "docs/images" / name).is_file()
    }


def documents(published):
    pages = handbook.render()
    # Validate all source templates, but keep local QA guides out of handbook updates.
    rendered = docs_text.render(ROOT)
    pages.update(
        {
            path: text
            for path, text in rendered.items()
            if path.relative_to(ROOT).as_posix() in docs_text.HANDBOOK
        }
    )
    if published:
        pages.update(docs_release.render(ROOT))
    return {
        path: text.encode()
        for path, text in pages.items()
        if not path.exists() or path.read_bytes() != text.encode()
    }


def refresh(pages, names):
    # Stage on the checkout's filesystem. Never mix a failed capture with
    # a successful text refresh, and replace each changed file atomically.
    with tempfile.TemporaryDirectory(dir=ROOT) as tmp:
        stage = Path(tmp)
        images = stage / "images"
        changes = {}
        if names:
            # Import review is a separate AppKit sheet. Run it in isolation
            # before any other streams, keeping both batches in the same stage.
            sheet = "import-review.png"
            if sheet in names and len(names) > 1:
                isolated = stage / "import"
                docs_capture.capture(ROOT, {sheet}, isolated)
                docs_capture.capture(ROOT, names - {sheet}, images)
                (isolated / sheet).rename(images / sheet)
            else:
                docs_capture.capture(ROOT, names, images)
            for name in sorted(names):
                dest = ROOT / "docs/images" / name
                data = (images / name).read_bytes()
                if not dest.exists() or dest.read_bytes() != data:
                    changes[dest] = images / name
        for index, (dest, data) in enumerate(pages.items()):
            staged = stage / str(index)
            staged.write_bytes(data)
            changes[dest] = staged
        for dest in changes:
            dest.parent.mkdir(parents=True, exist_ok=True)
            if dest.parent.resolve() != dest.parent or dest.is_symlink():
                raise ValueError(f"Refusing to replace a linked path: {dest}")
        for dest, staged in changes.items():
            staged.replace(dest)
        return sorted(str(path.relative_to(ROOT)) for path in changes)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--plan", action="store_true", help="show the plan without writing or building"
    )
    parser.add_argument("--published", action="store_true", help="check public downloads via gh")
    parser.add_argument(
        "--since", metavar="COMMIT", help="select views changed since a full commit ID"
    )
    parser.add_argument(
        "--screenshot",
        action="append",
        default=[],
        choices=sorted(ALL),
        metavar="NAME",
        help="also capture a named PNG (repeatable)",
    )
    parser.add_argument(
        "--all-screenshots", action="store_true", help="capture every Mac and web view"
    )
    release = parser.add_mutually_exclusive_group()
    release.add_argument(
        "--prepare-release",
        action="store_true",
        help="refresh views affected since the last release review",
    )
    release.add_argument(
        "--check-release",
        action="store_true",
        help="verify release documentation offline without writes",
    )
    args = parser.parse_args(argv)
    if args.check_release and (
        args.published or args.since or args.screenshot or args.all_screenshots or args.plan
    ):
        parser.error("--check-release must be used alone")
    paths = changed_paths(args.since) if args.since else []
    names = ALL if args.all_screenshots else screenshots(paths) | set(args.screenshot)
    pages = documents(args.published)
    if args.prepare_release or args.check_release:
        names = names | release_changes(pages)
    if args.check_release:
        if names or pages:
            changed = sorted(str(path.relative_to(ROOT)) for path in pages) + sorted(names)
            raise SystemExit(
                "Release documentation needs review. Run python3 scripts/refresh_docs.py "
                "--prepare-release on a Mac before selecting the release commit.\n"
                + "\n".join(changed)
            )
        print("Release documentation is current.")
        return
    if args.plan:
        plan = {
            "changed_paths": paths,
            "documents": sorted(str(path.relative_to(ROOT)) for path in pages),
            "screenshots": sorted(names),
        }
        print(json.dumps(plan, indent=2))
    else:
        changed = refresh(pages, names)
        print("\n".join(changed) if changed else "Documentation is current.")


if __name__ == "__main__":
    main()
