"""Assemble the same CLI directory from development or verified release app contents."""

import shutil
import subprocess


def assemble(root, contents, installation, completer=None):
    # Use the signed helper for this Mac when assembling a second architecture.
    binary = installation / "bin" / "rill"
    binary.parent.mkdir(parents=True)
    shutil.copy2(contents / "Helpers" / "rill", binary)
    for directory in ("Resources", "Frameworks"):
        shutil.copytree(contents / directory, installation / directory)
    for file in ("LICENSE", "THIRD_PARTY_NOTICES.txt", "Package.resolved"):
        shutil.copy2(root / file, installation / file)
    for guide in (
        "CLI.md",
        "CLI-COLLECTIONS.md",
        "CLI-REQUESTS.md",
        "CLI-REFERENCE.md",
        "CLI-OAUTH.md",
        "CLI-SELECTION.md",
        "CLI-TLS-DIAGNOSTICS.md",
        "TERMINAL-INTEGRATION.md",
    ):
        shutil.copy2(root / "docs" / guide, installation / guide)
    shutil.copy2(root / "scripts" / "demo-cli.sh", installation / "demo-cli.sh")
    completions = installation / "completions"
    completions.mkdir()
    for shell, filename in (("bash", "rill.bash"), ("zsh", "_rill"), ("fish", "rill.fish")):
        (completions / filename).write_bytes(
            subprocess.check_output([completer or binary, "completion", shell], timeout=15)
        )
    (installation / "README.txt").write_text(
        "Rill CLI for macOS 15+\n\n"
        "Extract and keep this entire directory together. Add its bin directory to PATH.\n"
        "Do not copy only bin/rill: Resources and Frameworks must remain beside bin.\n"
        "Try bash demo-cli.sh for a live, local walkthrough with a sample collection.\n"
        "Run bin/rill install to create a personal command, then rill doctor and rill help run. See CLI.md.\n"
        + (
            "Use the signed app disk image for a double-click installation.\n"
            if completer
            else "Development build with an ad hoc signature. Apple has not notarized it.\n"
        ),
        encoding="utf-8",
    )
