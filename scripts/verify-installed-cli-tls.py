#!/usr/bin/env python3
"""Exercise a trusted CLI archive with a synthetic 600-request mTLS collection."""

import argparse
import hashlib
import json
import platform
import re
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from contextlib import ExitStack
from functools import partial
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from installed_shells import verify_shells
from installed_workflows import run as run_workflows

OVERRIDES = ("runLinks", "runDelivery", "runManagementExtras", "runCleanup")
REQUESTS_PER_GROUP = 150
TOTAL_REQUESTS = len(OVERRIDES) * REQUESTS_PER_GROUP
SENTINEL = "rill-installed-tls-synthetic-secret"


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(block)
    return checksum.hexdigest()


def workspace_snapshot():
    # Compare metadata only. No personal workspace content enters this process.
    path = Path.home() / "Library/Application Support/Rill/workspace.json"
    try:
        status = path.stat()
    except FileNotFoundError:
        return None
    return status.st_ino, status.st_size, status.st_mtime_ns, status.st_ctime_ns


def require_desktop_closed():
    process = subprocess.run(["/usr/bin/pgrep", "-x", "Rill"], capture_output=True, check=False)
    require(process.returncode == 1, "Close Rill before running installed CLI acceptance.")


class Fixture(BaseHTTPRequestHandler):
    def __init__(self, observed, lock, peer, parity, *args):
        self.observed = observed
        self.lock = lock
        self.peer = peer
        self.parity = parity
        super().__init__(*args)

    def do_GET(self):
        with self.lock:
            index = len(self.observed)
            valid = (
                index < TOTAL_REQUESTS
                and index % 2 == self.parity
                and self.path == f"/verify/{index}"
                and self.connection.getpeercert(binary_form=True) == self.peer
                and self.headers.get("X-Run-Override") == "enabled"
                and self.headers.get("X-Fixture-Key") == SENTINEL
            )
            self.observed.append(valid)
        self.send_response(204 if valid else 400)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *_):
        pass


def start_server(stack, materials, client, parity, observed, lock):
    peer = ssl.PEM_cert_to_DER_cert((materials / f"{client}.pem").read_text())
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Fixture, observed, lock, peer, parity))
    stack.callback(server.server_close)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(materials / "server.pem", materials / "server.key")
    context.load_verify_locations(materials / "ca.pem")
    context.verify_mode = ssl.CERT_REQUIRED
    server.socket = context.wrap_socket(server.socket, server_side=True)
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    stack.callback(worker.join, 5)
    stack.callback(server.shutdown)
    return f"https://localhost:{server.server_port}"


def collection(groups):
    return {
        "info": {
            "name": "Installed CLI TLS acceptance",
            "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
        },
        "item": [
            {
                "name": override,
                "item": [
                    {
                        "name": f"Request {index + 1}",
                        "request": {
                            "method": "GET",
                            "url": "{{"
                            + ("rsaURL" if index % 2 == 0 else "ecURL")
                            + f"}}}}/verify/{index}",
                            "header": [
                                {"key": "X-Run-Override", "value": "{{" + override + "}}"},
                                {"key": "X-Fixture-Key", "value": "{{fixtureKey}}"},
                            ],
                        },
                    }
                    for index in indexes
                ],
            }
            for override, indexes in groups
        ],
    }


def write_json(path, document):
    path.write_text(json.dumps(document), encoding="utf-8")
    return path


def check_archive(archive, root, expected_source=None, expected_team=None):
    arch = platform.machine()
    part = r"(?:0|[1-9][0-9]{0,8})"
    match = re.fullmatch(
        rf"RillCLI-({part}\.{part}\.{part})-(arm64|x86_64)(-development)?\.zip", archive.name
    )
    require(match and match[2] == arch, "Expected the CLI ZIP for this Mac.")
    version, stable = match[1], match[3] is None
    checksum = Path(str(archive) + ".sha256").read_text(encoding="utf-8").split()[0]
    require(checksum == digest(archive), "CLI archive checksum mismatch.")
    provenance = json.loads(archive.with_suffix(".provenance.json").read_text(encoding="utf-8"))
    require(
        provenance["artifact"] == archive.name
        and provenance["architecture"] == arch
        and provenance["dirtySource"] is False,
        "Expected a clean source archive for this architecture.",
    )
    verify = ["/usr/bin/codesign", "--verify", "--strict", "--all-architectures"]
    if stable:
        team = provenance.get("team")
        require(
            provenance.get("tag") == "v" + version
            and provenance.get("sha256") == checksum
            and re.fullmatch("[0-9a-f]{40}", provenance.get("sourceCommit") or "")
            and isinstance(team, str)
            and re.fullmatch("[A-Z0-9]{10}", team)
            and (expected_team is None or team == expected_team),
            "Stable CLI tag, checksum, revision or signing team mismatch.",
        )
        requirement = (
            "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
            "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists "
            f'and certificate leaf[subject.OU] = "{team}"'
        )
        verify.append("-R=" + requirement)
    else:
        require(expected_team is None, "--team requires a stable CLI ZIP.")
    if expected_source is not None:
        require(
            provenance["sourceCommit"] == expected_source,
            "CLI archive source does not match the expected revision.",
        )
    subprocess.run(["/usr/bin/ditto", "-x", "-k", archive, root], check=True, timeout=60)
    installation = root.resolve() / archive.stem
    binary = installation / "bin" / "rill"
    libraries = (installation / "Frameworks").glob("*.dylib") if stable else ()
    for executable in (binary, installation / "Resources" / "protoc", *libraries):
        require(
            executable.is_file() and executable.resolve() == executable, "Unsafe CLI executable."
        )
        subprocess.run([*verify, executable], check=True, timeout=10)
        subprocess.run(["/usr/bin/lipo", executable, "-verify_arch", arch], check=True, timeout=10)
    for key, name in (
        ("packageResolvedSHA256", "Package.resolved"),
        ("noticesSHA256", "THIRD_PARTY_NOTICES.txt"),
    ):
        actual = digest(installation / name)
        # Historical development ZIPs can lack these hashes.
        if stable or expected_source is not None or key in provenance:
            require(provenance.get(key) == actual, f"CLI provenance mismatch for {name}.")
        if expected_source is not None:
            require(
                digest(Path(__file__).resolve().parents[1] / name) == actual,
                f"CLI source mismatch for {name}.",
            )
    actual_version = subprocess.check_output([binary, "--version"], timeout=10, text=True).strip()
    require(actual_version == version, "CLI archive version mismatch.")
    doctor = subprocess.check_output([binary, "doctor", "--json"], timeout=10)
    require(json.loads(doctor)["passed"], "Relocated CLI doctor failed.")
    return binary, provenance["sourceCommit"], checksum


def run_acceptance(binary, root):
    materials = root / "TLS inputs"
    generator = Path(__file__).with_name("tls-fixture.py")
    subprocess.run(
        [sys.executable, generator, materials, "--materials-only"], check=True, timeout=30
    )
    (materials / "RSA password.txt").write_text("rill-fixture\n", encoding="utf-8")
    (materials / "EC password.txt").write_text(" rill-fixture \r\n", encoding="utf-8")
    observed = []
    lock = threading.Lock()
    with ExitStack() as stack:
        rsa_url = start_server(stack, materials, "client", 0, observed, lock)
        ec_url = start_server(stack, materials, "ec-client", 1, observed, lock)
        values = dict.fromkeys(OVERRIDES, "disabled")
        values.update(rsaURL=rsa_url, ecURL=ec_url, fixtureKey=SENTINEL)
        environment = write_json(
            root / "acceptance environment.json",
            {
                "_postman_variable_scope": "environment",
                "values": [
                    {"key": key, "value": value, "enabled": True} for key, value in values.items()
                ],
            },
        )
        source = write_json(
            root / "acceptance collection.json",
            collection(
                (key, range(group * REQUESTS_PER_GROUP, (group + 1) * REQUESTS_PER_GROUP))
                for group, key in enumerate(OVERRIDES)
            ),
        )
        identities = [
            {"origin": rsa_url, "pkcs12": "client.p12", "passphraseFile": "RSA password.txt"},
            {
                "origin": ec_url,
                "certificate": "ec-client.pem",
                "key": "ec-client-encrypted.pem",
                "passphraseFile": "EC password.txt",
            },
        ]
        manifest = write_json(
            materials / "client identities.json", {"schemaVersion": 1, "identities": identities}
        )
        inputs = [source, environment, *materials.iterdir()]
        before = [digest(path) for path in inputs]
        workspace = workspace_snapshot()
        report = root / "acceptance report.json"
        started = time.monotonic()
        result = subprocess.run(
            [
                binary,
                "run",
                source,
                "--environment-file",
                environment,
                "--ssl-client-map",
                manifest,
                "--ca-cert",
                materials / "ca.pem",
                "--color",
                "never",
                "--detail",
                "--report",
                report,
                *(option for key in OVERRIDES for option in ("--env-var", f"{key}=enabled")),
            ],
            cwd=root,
            capture_output=True,
            timeout=180,
            check=False,
        )
        elapsed = round(time.monotonic() - started, 2)
        require(
            result.returncode == 0 and observed == [True] * TOTAL_REQUESTS,
            f"Run failed with exit {result.returncode} after {len(observed)} HTTP requests.",
        )
        require(
            b"PASSED" in result.stdout and b"Request visits" in result.stdout,
            "Terminal report missing.",
        )
        report_bytes = report.read_bytes()
        outcomes = json.loads(report_bytes)["outcomes"]
        require(
            len(outcomes) == TOTAL_REQUESTS
            and all(row["state"] == "passed" and row["status"] == 204 for row in outcomes),
            "JSON report does not record all successful requests.",
        )
        ordinary_output = result.stdout + result.stderr + report_bytes
        require(
            all(
                marker not in ordinary_output
                for marker in (SENTINEL.encode(), b"rill-fixture", b"-----BEGIN")
            ),
            "Ordinary output disclosed a synthetic credential marker.",
        )
        require(
            before == [digest(path) for path in inputs], "Acceptance run changed an input file."
        )
        require(workspace == workspace_snapshot(), "Default workspace metadata changed.")
        return elapsed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "archive", type=Path, help="trusted CLI ZIP with checksum and provenance sidecars"
    )
    parser.add_argument("--source-commit", help="require the archive's exact source revision")
    parser.add_argument("--team", help="require a stable archive signed by this Apple team ID")
    parser.add_argument(
        "--fish", type=Path, help="also verify completions with this Fish executable"
    )
    args = parser.parse_args()
    require_desktop_closed()
    with tempfile.TemporaryDirectory(prefix="Rill installed TLS ") as temporary:
        root = Path(temporary)
        binary, source, checksum = check_archive(
            args.archive.resolve(), root, args.source_commit, args.team
        )
        shells = verify_shells(binary, root, args.fish.resolve(strict=True) if args.fish else None)
        workspace = workspace_snapshot()
        elapsed = run_acceptance(binary, root)
        workflows = run_workflows(binary, root, root / "TLS inputs")
        require(workspace == workspace_snapshot(), "Default workspace metadata changed.")
    require_desktop_closed()
    print(
        json.dumps(
            {
                "sourceCommit": source,
                "archiveSHA256": checksum,
                "macOS": platform.mac_ver()[0],
                "shells": shells,
                "workflows": workflows,
                "architecture": platform.machine(),
                "tlsProvider": ssl.OPENSSL_VERSION,
                "requests": TOTAL_REQUESTS,
                "seconds": elapsed,
                "result": "passed",
            },
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
