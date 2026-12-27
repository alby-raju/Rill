"""Exercise the team CLI workflows with temporary files and a gated loopback HTTP server."""

import argparse
import json
import os
import re
import select
import subprocess
import tempfile
import threading
import time
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

TOKEN_KEY = "RILL_TEAM_FIXTURE_TOKEN"
TOKEN = "private-test-bearer"
FIRST = "/profile?test=private-query"
LAST = "/gated"
PLACEHOLDER = "http://127.0.0.1:1"
ANSI = re.compile(rb"\x1b\[[0-9;]*m")


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def redacted(data):
    for marker in (TOKEN, "private-query", "private-body"):
        check(marker.encode() not in data, "sensitive fixture value in output")


@contextmanager
def fixture():
    calls = []
    waiting = threading.Event()
    release = threading.Event()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            calls.append(self.path)
            status = 404
            if self.path in (FIRST, LAST):
                if self.headers.get_all("Authorization") != [f"Bearer {TOKEN}"]:
                    status = 401
                elif self.path == FIRST:
                    status = 200
                else:
                    waiting.set()
                    status = 201 if release.wait(20) else 504
            if self.path == "/unchecked":
                status = 503
            body = b'{"message":"private-body"}'
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}", calls, waiting, release
        finally:
            release.set()
            server.shutdown()
            thread.join(timeout=5)


def verify_progress(command, folder, environment, waiting, release):
    """Keep the second HTTP response blocked until the first result appears on stderr."""
    with subprocess.Popen(
        command,
        cwd=folder,
        env=environment,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    ) as process:
        early = b""
        try:
            check(waiting.wait(10), "second request never arrived at the gate")
            deadline = time.monotonic() + 8
            while True:
                remaining = max(0, deadline - time.monotonic())
                check(
                    select.select([process.stderr], [], [], remaining)[0], "progress was buffered"
                )
                chunk = os.read(process.stderr.fileno(), 4096)
                check(chunk, "CLI exited before reporting the first attempt")
                early += chunk
                check(len(early) <= 65536, "unexpected progress volume")
                if any(
                    b"Read profile" in line and b"HTTP 200" in line
                    for line in ANSI.sub(b"", early).splitlines()
                ):
                    break
            check(process.poll() is None, "CLI exited while the second response was gated")
            release.set()
            summary, tail = process.communicate(timeout=10)
        finally:
            release.set()
            if process.poll() is None:
                process.kill()
                process.wait()
        check(process.returncode == 0, "live progress run failed")
        redacted(early + tail + summary)
        lines = ANSI.sub(b"", early + tail).splitlines()
        for name, status in [(b"Read profile", b"HTTP 200"), (b"Gated step", b"HTTP 201")]:
            check(sum(name in line and status in line for line in lines) == 1, "attempt progress")
        check(ANSI.search(early) and ANSI.search(summary), "forced color missing")
        plain = ANSI.sub(b"", summary)
        check(b"PASSED" in plain and re.search(rb"Request visits\s+2\s+2\s+0", plain), "run tally")


def verify(cli, folder, server, calls, waiting, release):
    environment = dict(os.environ)
    environment.pop(TOKEN_KEY, None)
    authorized = {**environment, TOKEN_KEY: TOKEN}

    def run(*args, code=0, env=environment, executable=cli):
        result = subprocess.run(
            [executable, *args],
            cwd=folder,
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=20,
        )
        redacted(result.stdout + result.stderr)
        check(result.returncode == code, f"{args[0]} returned {result.returncode}, expected {code}")
        return result

    destination = folder / "test bin"
    link = destination / "rill"
    install = ["install", "--bin-dir", destination, "--json"]
    preview = run(*install, "--dry-run")
    check(
        json.loads(preview.stdout)["state"] == "wouldInstall" and not destination.exists(),
        "install preview",
    )
    run(*install)
    check(link.is_symlink() and link.resolve() == cli, "install symlink")
    check(json.loads(run(*install).stdout)["state"] == "alreadyInstalled", "repeat install")
    check(run("--version", executable=link).stdout == run("--version").stdout, "linked CLI")
    collision = folder / "occupied"
    collision.mkdir()
    (collision / "rill").write_bytes(b"existing")
    run("install", "--bin-dir", collision, code=2)
    check((collision / "rill").read_bytes() == b"existing", "install replaced another file")

    run("install", "--bin-dir", collision / "rill", "--dry-run", code=2)
    run("install", "--bin-dir", folder / "misleading:path", code=2)

    def item(name, path):
        return {"name": name, "request": {"method": "GET", "url": PLACEHOLDER + path}}

    source = folder / "collection.json"
    info = {
        "name": "Sample",
        "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
    }
    group = {
        "name": "Account",
        "auth": {"type": "bearer", "bearer": [{"key": "token", "value": "{{token}}"}]},
        "item": [item("Read profile", FIRST), item("Gated step", LAST)],
    }
    collection = {"info": info, "item": [item("Unchecked", "/unchecked"), group]}
    original = json.dumps(collection).encode()
    source.write_bytes(original)
    binding = ["--secret-env", f"token={TOKEN_KEY}"]
    selection = ["--request", "/Account/Read profile"]
    target = ["--server", server]
    single = ["run", source, *binding, *selection, *target]

    # The process token is deliberately absent for both offline operations.
    checked = json.loads(run("preflight", source, *selection, *binding, "--json").stdout)
    check(checked["checks"]["requestSelected"] and not checked["sendsRequests"], "preflight")
    hidden = run(*single, "--dry-run", "--json").stdout
    check(
        server.encode() not in hidden and "origins" not in json.loads(hidden)["steps"][0],
        "default origin privacy",
    )
    plan = json.loads(run(*single, "--dry-run", "--show-origins", "--json").stdout)
    check(plan["selection"] == "request" and plan["baseSteps"] == 1, "dry-run selection")
    step = plan["steps"][0]
    check(step["origins"] == [server] and step["source"] == "/item/1/item/0", "target origin")
    run(*single, code=2)
    run(*single, "--env-var", "token=conflict", env=authorized, code=2)
    run(*single, "--folder", "/Account", env=authorized, code=2)
    run("run", source, "--server", server + "/extra", code=2)
    unsafe = folder / "conflicts.json"
    for request in [
        {"method": "GET", "url": "https://127.0.0.1:1/secure"},
        {
            "method": "GET",
            "url": PLACEHOLDER + "/host",
            "header": [{"key": "Host", "value": "127.0.0.1:1"}],
        },
    ]:
        unsafe.write_text(
            json.dumps({"info": info, "item": [{"request": request}]}), encoding="utf-8"
        )
        run("run", unsafe, *target, code=2)
    defaults = json.loads(
        run("run", source, *binding, *selection, "--dry-run", "--show-origins", "--json").stdout
    )
    check(defaults["steps"][0]["origins"] == [PLACEHOLDER], "original origin")
    run(*single, "--report", folder, env=authorized, code=2)
    config = folder / "config.json"
    for key, value in [("server", server), ("secret-env", binding[1]), ("oauth-endpoint", server)]:
        config.write_text(
            json.dumps({"kind": "rill.run-config", "schemaVersion": 1, "options": {key: value}}),
            encoding="utf-8",
        )
        run(*single, "--config", config, env=authorized, code=2)
    check(not calls, "offline checks or invalid options sent traffic")

    report = folder / "report.json"
    live = ["--progress", "always", "--color", "always"]
    sent = run(*single, *live, "--json", "--report", report, env=authorized)
    check(not sent.stderr and json.loads(sent.stdout)["attempts"] == 1, "JSON progress suppression")
    redacted(report.read_bytes())
    silent = run(*single, *live, "--quiet", env=authorized)
    check(not silent.stderr and not silent.stdout, "quiet progress suppression")
    check(calls == [FIRST, FIRST], "single request sent an unexpected path")
    command = [cli, "run", source, "--folder", "/Account", *target, *binding, *live]
    verify_progress(command, folder, authorized, waiting, release)
    check(calls == [FIRST, FIRST, FIRST, LAST], "folder request order")
    check(source.read_bytes() == original, "collection changed")

    # Import only the credential-free request into a disposable workspace.
    saved = folder / "saved.json"
    clean = folder / "unchecked.json"
    clean.write_text(json.dumps({"info": info, "item": collection["item"][:1]}), encoding="utf-8")
    workspace = ["--workspace", saved]
    check(json.loads(run("init", *workspace, "--json").stdout)["created"], "init receipt")
    run("collection-import", clean, "--format", "postman", *workspace, "--apply")
    previous = saved.read_bytes()
    before = len(calls)
    run("run-request", "Unchecked", *workspace, "--endpoint", server, code=2)
    run("run-collection", "Sample", *workspace, *target, "--header", "X-Test: ignored", code=2)
    run(
        "graphql",
        *workspace,
        "--endpoint",
        server,
        "--query-file",
        source,
        "--output",
        source,
        "--overwrite",
        code=2,
    )
    run(
        "grpc",
        *workspace,
        "--endpoint",
        server,
        "--method",
        "api/Op",
        "--data-file",
        source,
        "--output",
        source,
        "--overwrite",
        code=2,
    )
    run("ws", *workspace, "--endpoint", server.replace("http:", "ws:"), "--wait", "invalid", code=2)
    check(
        source.read_bytes() == original and len(calls) == before,
        "invalid options modified inputs or sent traffic",
    )
    for args in [
        ["run-request", "Unchecked", *workspace],
        ["run-collection", "Sample", *workspace],
        ["run", saved, "--format", "native"],
    ]:
        failed = run(*args, *target, "--json", code=4)
        check(not json.loads(failed.stdout)["passed"], "unchecked HTTP 503 passed")
    check(calls[before:] == ["/unchecked"] * 3, "saved or native server override")
    check(saved.read_bytes() == previous, "saved workspace changed")
    expected = json.loads(previous)
    expected["requests"][0]["expectedStatus"] = "503"
    saved.write_text(json.dumps(expected), encoding="utf-8")
    success = run("run-request", "Unchecked", *workspace, *target, "--progress", "never")
    check(not success.stderr and b"PASSED" in success.stdout, "explicit HTTP 503 check ignored")
    failed_run = run(
        "run",
        source,
        *target,
        "--request",
        "/Unchecked",
        "--progress",
        "always",
        "--retries",
        "1",
        env={**environment, "NO_COLOR": "1"},
        code=4,
    )
    check(b"\x1b" not in failed_run.stderr + failed_run.stdout, "auto color with NO_COLOR")
    check(
        failed_run.stderr.count(b"HTTP 503") == 2 and b"retry 1" in failed_run.stderr, "live retry"
    )
    check(
        re.search(rb"Request visits\s+1\s+0\s+1", failed_run.stdout), "retry counted as extra visit"
    )
    check(re.search(rb"Checks .all attempts.\s+2\s+0\s+2", failed_run.stdout), "retry checks")
    html = folder / "run.html"
    replay = run(*single, "--report", html, "--report-format", "html", env=authorized)
    check(not replay.stderr and b"\x1b" not in replay.stdout, "automatic progress in pipes")
    redacted(html.read_bytes())
    check(
        server.encode() not in html.read_bytes() and TOKEN_KEY.encode() not in html.read_bytes(),
        "private replay inputs",
    )
    print(
        "PASS install, selection, process secrets, target origins, live progress, retries and HTTP checks"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True, type=Path)
    cli = parser.parse_args().cli.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="Rill team ") as folder, fixture() as server:
        verify(cli, Path(folder), *server)


if __name__ == "__main__":
    main()
