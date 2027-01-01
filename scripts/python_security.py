"""Apply the pinned Ruff security rules to the complete first-party Python inventory."""

import ast
import hashlib
import json
import re
import shutil
import subprocess
from collections import defaultdict
from pathlib import Path

# S101 is expected for test expectations only. Production inputs, packaging checks
# and HTTP fixture bounds must still work under python -O.
ASSERTION_SCRIPTS = {
    "scripts/compare-httpie-terminal.py",
    "scripts/held_response.py",
    "scripts/installed_mock.py",
    "scripts/installed_shells.py",
    "scripts/installed_workflows.py",
    "scripts/script-conformance/run.py",
    "scripts/test-ad-hoc-transport.py",
    "scripts/test-http-terminal.py",
    "scripts/validate-clients.py",
    "scripts/verify-httpie-runtime.py",
    "scripts/verify-migrations.py",
    "scripts/verify-project-tools.py",
    "scripts/verify-review-workflow.py",
}

# Only S603 and S607 are eligible for this review. Pin exact argv-based
# subprocess expressions, including arguments and keyword options. This
# includes two tests invoking shells with deliberately assembled scripts.
# Other rules still apply inside these expressions. A change to a call or
# its multiplicity requires fresh review. Unrelated line shifts are fine.
REVIEWED_PROCESSES = {
    "Tests/ConversationEvaluation/evaluate.py": "9dfd5c31acebb284206318fe",
    "Tests/ConversationEvaluation/session_language.py": "db15d7924f72e4f804db9d58",
    # Fixed interpreter and local TLS fixture generate disposable certificates.
    "scripts/agent-auth-fixture.py": "cb4b1adb368ee835d37ba784",
    # Forward synthetic trial frames to the supplied local RillCLI with fixed MCP flags.
    "scripts/agent_review_observer.py": "4a686f121d3d69089bca52de",
    # Opt-in macOS trial. Compile the local Keychain helper in a private directory,
    # pass its import secret through stdin, and serve generated files with stock Apache.
    "scripts/agent-tls-fixture.py": "4f610d9a46e0a5103e036754",
    "scripts/agent_tls_materials.py": "56ea7fa192747399d7243014",
    "scripts/agent_tls_server.py": "ba90834509e8ca6128349e04",
    "scripts/benchmark-cli.py": "3c59de27634f4afe27c46d39",
    "scripts/benchmark-desktop.py": "739ee09cf8f0f4d28ac938b2",
    "scripts/build-verification-kit.py": "19b08b48d0ab319ca5bfa45d",
    "scripts/ci-plan.py": "99cd85aab59aede66a597e14",
    "scripts/cli_layout.py": "ca2fc5088fce115c88e03849",
    "scripts/collect-dependency-notices.py": "61fa33022cfc34b7f46d4de9",
    "scripts/compare-httpie-terminal.py": "31f746aebc739b8cd8b76ae0",
    "scripts/compare-httpie.py": "0dd9ffdf1a6de114ada0f188",
    "scripts/developer-id.py": "cde841c5afaafc808ed68d43",
    "scripts/docs_capture.py": "3b0cb0064fb2295c82347692",
    "scripts/docs_release.py": "9134efdb70b342092b129a5c",
    "scripts/installed_mock.py": "627f3b533a010ba85ac12d84",
    "scripts/installed_shells.py": "e80c46681fd3e55625353ac3",
    "scripts/installed_workflows.py": "31b520b00dc90bce944f0a6e",
    "scripts/package-cli.py": "31a2bce6c1b656ebcfd95960",
    "scripts/performance.py": "69024c6abd25de94eb31054a",
    # Fixed macOS tools copy the development build and launch the temporary synthetic app.
    # Launch only the disposable Debug bundle with window restoration disabled.
    "scripts/preview_app.py": "2cec30e65c2721b7b38d27ad",
    "scripts/python_security.py": "2fff21ec3a1e355a47a9ac7a",
    "scripts/refresh_docs.py": "02deff2037bf4ba4c0dc40aa",
    "scripts/script-conformance/run.py": "21efeaa58727537cb3ddf4f7",
    # Fixed Opengrep argv includes full interfile depth with a bounded process timeout.
    "scripts/security-scan.py": "4334f0e0101ffa634d720105",
    "scripts/stable-release.py": "cde841c5afaafc808ed68d43",
    "scripts/sync_service.py": "d304a7853174806322584e80",
    "scripts/test-ad-hoc-transport.py": "59f2a76645c606e346a8c42a",
    "scripts/test-http-terminal.py": "6e31633dd32b32a203275716",
    "scripts/tests/test_release_metadata.py": "e477ea4d5db963ba4d0f2106",
    "scripts/tests/test_release_staging.py": "6985e0b94b1bbe9c6cd16632",
    "scripts/tests/test_repository_checks.py": "5ec3b0a196b5852248b178a7",
    "scripts/tls-fixture.py": "2ea14130a389bcf0d5a9f882",
    "scripts/validate-clients.py": "b21aebe20c9ef48f85b7f29c",
    "scripts/validate-release.py": "7a33368879b112b941ccd0a1",
    "scripts/verify-cli-team.py": "6cc951a57df284f63310b02a",
    # terminal_preview uses the absolute CLI, synthetic IDs, isolated HOME and --dry-run.
    "scripts/verify-mcp-auth.py": "c940447e51e791e198468400",
    # Local CLI with temporary project files, setup flags and test-only origins.
    "scripts/verify-mcp.py": "a5d4a19d98ca7a77f7e4aa0c",
    "scripts/verify-development-image.py": "792e490280413f21040b6448",
    "scripts/verify-httpie-runtime.py": "82beb0759d8d3a8f0511e93f",
    # Relocated test app, restoration disabled for both launch checks.
    "scripts/verify-installed-app.py": "5916affda5cd31d5ff85672b",
    "scripts/verify-installed-cli-tls.py": "d737492a1eab99e760d75710",
    "scripts/verify-migrations.py": "611624c2aa79ec8b9b64e860",
    "scripts/verify-project-tools.py": "e6a2bfe728d322915fb199b2",
    "scripts/verify-review-workflow.py": "896d1ee28a18edf21ea19b5d",
    "scripts/verify-tab-resizing.py": "02b88700f4d943552e3e856e",
    "verification/verify.py": "030e72b62710b9a74bfc90dd",
    "verification/verify_brokers.py": "bc3287cd078bb127dcf1a856",
    "verification/verify_grpc.py": "f2a67362d86d6f65f551a097",
    "verification/verify_kafka.py": "413183d7cd5d3ac54f1d08cb",
}

# S105 values are deliberately public test fixtures.
FIXTURES = {
    "scripts/agent-spec-fixture.py": {"trial-42"},
    "scripts/verify-mcp.py": {"fixture-issued-token"},
    "scripts/compare-httpie-terminal.py": {"Bearer synthetic-session-token"},
    "scripts/tls-fixture.py": {"fixture-oauth-secret", "fixture-issued-token"},
    "scripts/verify-cli-team.py": {"RILL_TEAM_FIXTURE_TOKEN", "private-test-bearer"},
}

# S310: fixed OSV endpoint or loopback-only self-checks. S324: WebSocket
# protocol handshake in the test fixture, never a credential digest.
REVIEWED_CALLS = {
    ("scripts/security-audit.py", "S310"): {"urlopen(request, timeout=60)"},
    ("verification/verify.py", "S310"): {
        "urllib.request.Request(base + path, data=data, headers=headers or {}, method=method)",
        "urllib.request.urlopen(request, timeout=5)",
    },
    ("scripts/live-fixture.py", "S324"): {
        'hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode())'
    },
}


def _ruff(*arguments, source=b""):
    executable = shutil.which("ruff")
    if not executable:
        raise RuntimeError("Missing Ruff")
    try:
        result = subprocess.run(
            [executable, *arguments], capture_output=True, timeout=90, input=source
        )
    except (OSError, subprocess.SubprocessError):
        raise RuntimeError("Ruff execution failed") from None
    if result.stderr or result.returncode not in (0, 1):
        raise RuntimeError("Ruff failed to analyze the Python inventory")
    return result


def _report(result):
    try:
        findings = json.loads(result.stdout)
    except ValueError:
        raise RuntimeError("Invalid Ruff report") from None
    if not isinstance(findings, list) or result.returncode != int(bool(findings)):
        raise RuntimeError("Incomplete Ruff report")
    return findings


def _findings(paths):
    requirements = Path(__file__).resolve().parents[1] / "requirements-dev.txt"
    pins = re.findall(r"^ruff==([0-9.]+)$", requirements.read_text(), re.MULTILINE)
    version = _ruff("--version")
    if len(pins) != 1 or version.returncode or version.stdout.strip() != f"ruff {pins[0]}".encode():
        raise RuntimeError("Expected the exact Ruff version in requirements-dev.txt")
    options = ["check", "--isolated", "--no-respect-gitignore", "--no-cache", "--select", "S"]
    files = ["--", *map(str, paths)]
    coverage = _ruff(*options, "--show-files", *files)
    if coverage.returncode or sorted(coverage.stdout.splitlines()) != sorted(
        str(path.resolve()).encode() for path in paths
    ):
        raise RuntimeError("Ruff coverage differs from the Python inventory")
    options.extend(["--ignore-noqa", "--output-format", "json"])
    # Parse synthetic input without executing it. Only the second line should
    # be flagged, even though the file tries to suppress the security rule.
    probe = _report(
        _ruff(
            *options,
            "--stdin-filename",
            "probe.py",
            "-",
            source=b"len([])\neval(data)  # noqa: S307\n",
        )
    )
    if len(probe) != 1 or not isinstance(probe[0], dict) or probe[0].get("code") != "S307":
        raise RuntimeError("Ruff security self-test failed")
    return _report(_ruff(*options, *files))


def _expression(tree, text, row, column):
    # Ruff uses code points, ast uses byte offsets. Match the most specific
    # expression including the highlighted argument for S607.
    offset = len(text.splitlines()[row - 1][: column - 1].encode())
    for node in ast.walk(tree):
        if isinstance(node, (ast.Call, ast.Constant)) and (
            (node.lineno, node.col_offset) <= (row, offset) < (node.end_lineno, node.end_col_offset)
        ):
            yield node


def _fingerprint(calls):
    return hashlib.sha256("\0".join(sorted(calls)).encode()).hexdigest()[:24]


def scan(paths: list[Path]) -> None:
    if not paths or len(set(paths)) != len(paths):
        raise RuntimeError("Expected distinct Python paths")
    sources = {}
    for path in paths:
        if (
            path.suffix != ".py"
            or not str(path).isprintable()
            or path.is_absolute()
            or path.resolve() != Path.cwd() / path
            or not path.is_file()
        ):
            raise RuntimeError("Invalid Python path in inventory")
        try:
            text = path.read_text(encoding="utf-8")
            sources[path.resolve()] = (path.as_posix(), text, ast.parse(text))
        except (ValueError, OSError, SyntaxError, RecursionError):
            raise RuntimeError(f"Cannot read or parse Python file {path}") from None

    calls = defaultdict(list)
    failures = []
    findings = _findings(paths)
    for item in findings:
        try:
            name, source, tree = sources[Path(item["filename"])]
            code = item["code"]
            row, col = item["location"]["row"], item["location"]["column"]
            if not re.fullmatch(r"S[0-9]+", code) or not (
                type(row) is int
                and type(col) is int
                and 1 <= row <= len(source.splitlines())
                and 1 <= col <= len(source.splitlines()[row - 1])
            ):
                raise ValueError
            ref = f"{name}:{row}:{col} {code}"
            if code == "S101" and name in ASSERTION_SCRIPTS:
                continue
            nodes = list(_expression(tree, source, row, col))
            if code == "S105" and any(
                isinstance(n, ast.Constant) and n.value in FIXTURES.get(name, ()) for n in nodes
            ):
                continue
            call = next((n for n in reversed(nodes) if isinstance(n, ast.Call)), None)
            if call:
                expression = ast.get_source_segment(source, call)
                if expression in REVIEWED_CALLS.get((name, code), ()):
                    continue
                if code in ("S603", "S607"):
                    calls[name].append((ref, code + " " + expression))
                    continue
            failures.append(ref)
        except (KeyError, IndexError, TypeError, ValueError):
            raise RuntimeError("Malformed or out-of-scope Ruff finding") from None
    for name, entries in calls.items():
        fingerprint = _fingerprint([entry for _, entry in entries])
        if fingerprint != REVIEWED_PROCESSES.get(name):
            failures.append(f"{name} subprocess calls require review ({fingerprint})")
            failures.extend(ref for ref, _ in entries)
    if failures:
        raise RuntimeError("Unreviewed Python security findings:\n" + "\n".join(sorted(failures)))
    print(f"Ruff security checked {len(paths)} Python files, {len(findings)} reviewed findings.")
