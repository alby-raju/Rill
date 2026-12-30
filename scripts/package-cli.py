#!/usr/bin/env python3
"""Package and verify a relocatable CLI-only archive from the already packaged app."""

import hashlib
import json
import platform
import plistlib
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from cli_layout import assemble
from package_notices import verify_app_notices, verify_cli_notices
from package_paths import ROOT, package_directory

DIST = package_directory()
APP = DIST / "Rill.app" / "Contents"


def run(*arguments: str) -> bytes:
    return subprocess.check_output(arguments, timeout=60, stderr=subprocess.PIPE)


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *_arguments: object) -> None:
        pass


def main() -> None:
    if platform.machine() != "arm64":
        raise SystemExit("Rill CLI packaging requires an Apple silicon Mac.")
    verify_app_notices(ROOT, APP.parent)
    with (APP / "Info.plist").open("rb") as handle:
        version = plistlib.load(handle)["CFBundleShortVersionString"]
    name = f"RillCLI-{version}-{platform.machine()}-development"
    with tempfile.TemporaryDirectory(prefix=".rill-cli.", dir=DIST) as temporary:
        stage = Path(temporary)
        installation = stage / name
        assemble(ROOT, APP, installation)
        # Exercise the actual ZIP in a path with spaces, away from the app layout.
        staged_archive = stage / (name + ".zip")
        run("ditto", "-c", "-k", "--keepParent", str(installation), str(staged_archive))
        relocated = stage / "relocated CLI with spaces" / name
        run("ditto", "-x", "-k", str(staged_archive), str(relocated.parent))
        verify_cli_notices(ROOT, relocated)
        executable = str(relocated / "bin" / "rill")
        if run(executable, "--version").decode().strip() != version:
            raise RuntimeError("Relocated CLI version mismatch")
        diagnostics = json.loads(run(executable, "doctor", "--json"))
        if not diagnostics["passed"] or not any(
            check["id"] == "protobufCompiler" and check["status"] == "passed"
            for check in diagnostics["checks"]
        ):
            raise RuntimeError("Relocated CLI or Protobuf compiler check failed")
        run("codesign", "--verify", "--strict", executable)
        source = stage / "fixture.proto"
        source.write_text(
            'syntax = "proto3"; import "google/protobuf/timestamp.proto"; '
            "message Fixture { google.protobuf.Timestamp time = 1; }\n",
            encoding="utf-8",
        )
        run(
            str(relocated / "Resources" / "protoc"),
            f"--proto_path={stage}",
            f"--proto_path={relocated / 'Resources' / 'protobuf-includes'}",
            f"--descriptor_set_out={stage / 'fixture.pb'}",
            str(source),
        )
        server = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            result = json.loads(
                run(
                    executable, "request", "GET", f"http://127.0.0.1:{server.server_port}", "--json"
                )
            )
            if result["status"] != 200:
                raise RuntimeError("Relocated CLI failed its loopback request")
        finally:
            server.shutdown()
            server.server_close()
            worker.join(timeout=5)
        archive = staged_archive.replace(DIST / staged_archive.name)
        (DIST / (archive.name + ".sha256")).write_text(
            f"{hashlib.sha256(archive.read_bytes()).hexdigest()}  {archive.name}\n",
            encoding="utf-8",
        )
        provenance = {
            "artifact": archive.name,
            "sourceCommit": run("git", "-C", str(ROOT), "rev-parse", "HEAD").decode().strip(),
            "dirtySource": bool(run("git", "-C", str(ROOT), "status", "--porcelain").strip()),
            "architecture": platform.machine(),
            "signing": "ad-hoc development; not notarized",
            "packageResolvedSHA256": hashlib.sha256(
                (ROOT / "Package.resolved").read_bytes()
            ).hexdigest(),
            "noticesSHA256": hashlib.sha256(
                (ROOT / "THIRD_PARTY_NOTICES.txt").read_bytes()
            ).hexdigest(),
            "verification": ["relocated doctor", "signature", "protobuf includes", "loopback HTTP"],
        }
        (DIST / (name + ".provenance.json")).write_text(
            json.dumps(provenance, indent=2) + "\n", encoding="utf-8"
        )
        print(f"Verified CLI-only archive: {archive.name}")


if __name__ == "__main__":
    main()
