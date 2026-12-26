"""Exercise completion files and resource discovery from an extracted macOS CLI."""

import json
import os
import shutil
import subprocess


def verify_shells(binary, root, fish=None):
    installation = binary.parent.parent
    home = root / "Isolated home"
    home.mkdir()
    completions = installation / "completions"
    environment = {
        "HOME": str(home),
        "PATH": str(binary.parent) + ":/usr/bin:/bin:/usr/sbin:/sbin",
        "RILL_COMPLETIONS": str(completions),
        "TERM": "xterm",
    }

    def invoke(*command):
        return subprocess.check_output(command, cwd=home, env=environment, timeout=20)

    for shell, name in (("bash", "rill.bash"), ("zsh", "_rill"), ("fish", "rill.fish")):
        assert invoke("rill", "completion", shell) == (completions / name).read_bytes()

    invoke(
        "/bin/bash",
        "--noprofile",
        "--norc",
        "-ec",
        r"""
        source "$RILL_COMPLETIONS/rill.bash"
        complete -p rill >/dev/null
        COMP_WORDS=(rill pref)
        COMP_CWORD=1
        _rill_complete
        [[ "${COMPREPLY[*]}" = preflight ]]
        COMP_WORDS=(rill run --iteration-data-f)
        COMP_CWORD=2
        _rill_complete
        [[ "${COMPREPLY[*]}" = --iteration-data-format ]]
        touch 'cases with spaces.csv'
        COMP_WORDS=(rill run cases)
        _rill_complete
        [[ "${COMPREPLY[0]}" = 'cases with spaces.csv' ]]
        rill help run
        """,
    )
    invoke(
        "/bin/zsh",
        "-dfec",
        r"""
        fpath=("$RILL_COMPLETIONS" $fpath)
        autoload -Uz compinit
        compinit -D -i
        [[ "$_comps[rill]" = _rill ]]
        # Capture the real autoloaded completion's arguments without needing a TTY.
        _arguments() {
            [[ "$1" = '1:command:('*'preflight '* ]] &&
            [[ "$*" = *'--iteration-data-format:value:_files'* ]] &&
            [[ "$*" = *'*:file:_files'* ]]
        }
        _rill
        rill help run
        """,
    )
    versions = {
        "bash": invoke("/bin/bash", "--version").decode().splitlines()[0],
        "zsh": invoke("/bin/zsh", "--version").decode().strip(),
    }
    if fish:
        invoke(
            fish,
            "--no-config",
            "-c",
            r"""
            source "$RILL_COMPLETIONS/rill.fish"; or exit 1
            contains -- preflight (complete -C 'rill pref' | string split -f1 \t); or exit 1
            contains -- --iteration-data-format (complete -C 'rill run --iteration-data-f' | string split -f1 \t); or exit 1
            rill help run
            """,
        )
        versions["fish"] = invoke(fish, "--version").decode().strip()

    # Reproduce a tap's versioned libexec tree and stable bin link in a private prefix.
    # The second link switch exercises replacement without editing shell profiles.
    prefix = home / "Brew prefix"
    link = prefix / "bin" / "rill"
    link.parent.mkdir(parents=True)
    for version in ("initial", "upgrade"):
        keg = prefix / "Cellar" / "rill-cli" / version / "libexec"
        keg.parent.mkdir(parents=True)
        shutil.copytree(installation, keg)
        staged = link.with_name("next")
        staged.symlink_to(os.path.relpath(keg / "bin" / "rill", link.parent))
        os.replace(staged, link)
        result = json.loads(invoke(link, "doctor", "--json"))
        assert result["passed"] and any(
            row["id"] == "protobufCompiler" and row["status"] == "passed"
            for row in result["checks"]
        )
        if version == "initial":
            # A separate host compiler beside the symlink must not count as bundled.
            (keg / "Resources" / "protoc").rename(link.parent / "protoc")
            missing = json.loads(invoke(link, "doctor", "--json"))
            assert any(
                row["id"] == "protobufCompiler" and row["status"] == "warning"
                for row in missing["checks"]
            )
    return versions
