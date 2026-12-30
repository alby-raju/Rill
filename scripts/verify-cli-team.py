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
from functools import partial
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from uuid import uuid4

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


def terminal_run(command, folder, environment, approve, before_reply):
    """Give only the disposable fixture a terminal. Keep stdout separate for JSON."""
    master, slave = os.openpty()
    prompt = re.compile(rb"(?m)^Type (APPROVE [0-9]{6}) and press Return to run once\.")
    review = bytearray()
    stdout = bytearray()
    deadline = time.monotonic() + 20
    try:
        with subprocess.Popen(
            command,
            cwd=folder,
            env=environment,
            stdin=slave,
            stderr=slave,
            stdout=subprocess.PIPE,
        ) as process:
            try:
                answered = False
                while True:
                    remaining = deadline - time.monotonic()
                    check(remaining > 0, "terminal review timed out")
                    ready = select.select([master, process.stdout], [], [], remaining)[0]
                    check(ready, "terminal review timed out")
                    if master not in ready:
                        chunk = os.read(process.stdout.fileno(), 4096)
                        if not chunk:
                            break
                        stdout.extend(chunk)
                        check(len(stdout) <= 1048576, "unexpected JSON volume")
                        continue
                    chunk = os.read(master, 4096)
                    check(chunk, "terminal closed unexpectedly")
                    review.extend(chunk)
                    check(len(review) <= 65536, "unexpected terminal output volume")
                    match = prompt.search(review)
                    if match and not answered:
                        check(approve is not None, "invalid plan reached user confirmation")
                        redacted(review)
                        if before_reply:
                            before_reply()
                        answer = match[1] if approve else b"DECLINE"
                        os.write(master, answer + b"\n")
                        answered = True
                process.wait(timeout=2)
                check(approve is None or answered, "missing confirmation challenge")
                return subprocess.CompletedProcess(
                    command, process.returncode, bytes(stdout), bytes(review)
                )
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait(timeout=2)
    finally:
        os.close(master)
        os.close(slave)


def verify_agent_preview(run, saved, server, calls):
    """Exercise the generated preview against a disposable copy with a missing named secret."""
    before = len(calls)
    guide = json.loads(run("help", "--json").stdout)
    markdown = run("help", "--agent").stdout.decode()
    previews = {cmd["name"]: cmd.get("previewArguments", []) for cmd in guide["commands"]}
    for name in (
        "run",
        "run-request",
        "run-collection",
        "run-folder",
        "contract-check",
        "contract-run",
        "perf",
    ):
        args = previews[name]
        check("--dry-run" in args and "--show-origins" not in args, f"unsafe {name} preview")
        check(f"`rill {' '.join(args)}`" in markdown, f"missing {name} preview in agent guide")

    copy = saved.with_name("agent-preview.json")
    workspace = json.loads(saved.read_bytes())
    request = workspace["requests"][0]
    request["url"] = server + FIRST
    request["headers"] = [
        {
            "id": str(uuid4()),
            "enabled": True,
            "name": "Authorization",
            "value": "{{secret:PRIVATE_MARKER}}",
        }
    ]
    original = json.dumps(workspace).encode()
    copy.write_bytes(original)
    inputs = {"{requestID}": request["id"], "{workspace}": copy}
    preview = [inputs.get(arg, arg) for arg in previews["run-request"]]
    for show in (False, True):
        result = run(*preview, *(["--show-origins"] if show else []))
        output = result.stdout + result.stderr
        check(b"PRIVATE_MARKER" not in output and b"/profile" not in output, "private plan data")
        plan = json.loads(result.stdout)
        check(plan["kind"] == "rill.saved-run-plan" and not plan["sendsRequests"], "saved plan")
        (step,) = plan["selection"]["steps"]
        check(
            step["requestID"] == request["id"] and step["runtimeValidationDeferred"],
            "secret preflight",
        )
        if show:
            check(step["origin"] == server, "explicit origin preview")
        else:
            check("origin" not in step and b"127.0.0.1" not in output, "default origin privacy")
        check(
            len(calls) == before and copy.read_bytes() == original, "agent preview had side effects"
        )


def verify_agent_workflows(run, saved, source, server, calls, authorized):
    """Use only the generated argument arrays and discovered IDs or pointers to select targets."""
    before = len(calls)
    guide = json.loads(run("help", "--json").stdout)
    workflows = {row["id"]: row for row in guide["workflows"]}
    mcp = json.loads(run("help", "mcp", "--json").stdout)
    check(mcp["workflows"] == guide["workflows"], "MCP catalog diverged")
    check(
        mcp["commands"][0]["arguments"] == ["mcp", "--project", "{file}"]
        and mcp["limits"]["reviewedCount"] == [1, 500]
        and mcp["limits"]["reviewedConcurrency"] == [1, 10],
        "MCP startup or reviewed limits",
    )
    for command in ("run", "perf", "run-request", "run-collection"):
        scoped = json.loads(run("help", command, "--json").stdout)["workflows"]
        check(scoped and all(item["arguments"][0] == command for item in scoped), "focused help")
    guide_file = saved.with_name("AGENTS.md")
    run("help", "project-inspect", "--agent", "--output", guide_file)
    guide_bytes = guide_file.read_bytes()
    run("help", "--agent", "--output", guide_file, code=2)
    check(guide_file.read_bytes() == guide_bytes, "existing agent guidance overwritten")
    for flow in workflows.values():
        for key in ("previewArguments", "arguments"):
            check(
                " ".join(flow[key]).encode() in guide_bytes, "Markdown and JSON workflows disagree"
            )

    def inventory(path, kind):
        raw = run(*(path if arg == "{file}" else arg for arg in guide["discoveryArguments"])).stdout
        for marker in (b"127.0.0.1", b"/profile", b"Authorization", b"base_url"):
            check(marker not in raw, "target inventory included private fields")
        data = json.loads(raw)
        check(
            data["kind"] == "rill.project-targets"
            and data["schemaVersion"] == 1
            and data["format"] == kind
            and not data["sendsRequests"],
            "target discovery",
        )
        return data

    def field(name, value):
        return {"id": str(uuid4()), "enabled": True, "name": name, "value": value}

    project = saved.with_name("agent workspace.json")
    workspace = json.loads(saved.read_bytes())
    request = workspace["requests"][0]
    request.update(
        name="Read profile",
        url="{{base_url}}" + FIRST,
        headers=[field("Authorization", f"Bearer {TOKEN}")],
    )
    workspace["environments"] = [
        {"id": str(uuid4()).upper(), "name": name, "variables": [field("base_url", base)]}
        for name, base in (("Development", server + "/dev"), ("Staging", server))
    ]
    dev, staging = workspace["environments"]
    workspace["selectedEnvironmentID"] = dev["id"]
    original = json.dumps(workspace).encode()
    project.write_bytes(original)
    check(b"Staging" not in run("project-inspect", project, "--json").stdout, "implicit names")
    run("project-inspect", project, "--targets", code=2)
    run("project-diff", project, project, "--targets", "--json", code=2)
    native = inventory(project, "native")
    (item,) = native["requests"]
    (group,) = native["collections"]
    environments = {row["name"]: row["id"] for row in native["environments"]}
    check(
        item["name"] == "Read profile"
        and item["method"] == "GET"
        and item["collectionID"] == group["id"]
        and group["name"] == "Sample"
        and environments["Staging"] == staging["id"]
        and native["selectedEnvironmentID"] == environments["Development"] == dev["id"],
        "native membership or environment selection",
    )
    postman = inventory(source, "postman")
    folder = postman["collections"][0]["pointer"]
    pointer = postman["requests"][1]["pointer"]
    check(
        folder == "/item/1"
        and pointer == folder + "/item/0"
        and postman["requests"][1]["folderPointer"] == folder,
        "Postman selectors",
    )
    check(len(calls) == before and project.read_bytes() == original, "discovery had side effects")

    def arguments(key, **changes):
        values = {**inputs, **changes}
        return [
            values[arg[1:-1]] if arg.startswith("{") else arg for arg in workflow[key]
        ] + options

    for name, paths in (
        ("native-request", [FIRST]),
        ("native-collection", [FIRST]),
        ("native-load", [FIRST] * 3),
        ("postman-request", [FIRST]),
        ("postman-folder", [FIRST, LAST]),
    ):
        workflow = workflows[name]
        is_native = name.startswith("native-")
        inputs = dict(
            file=project if is_native else source,
            requestID=item["id"],
            collectionID=group["id"],
            environmentID=environments["Staging"],
            count="3",
            concurrency="2",
            rampMilliseconds="0",
            pointer=folder if name == "postman-folder" else pointer,
        )
        options = [] if is_native else ["--server", server, "--secret-env", f"token={TOKEN_KEY}"]
        before = len(calls)
        preview = json.loads(run(*arguments("previewArguments"), "--show-origins").stdout)
        check(not preview["sendsRequests"] and preview["baseSteps"] == len(paths), name)
        inputs["planID"] = preview["planID"]
        if is_native:
            selection = preview["selection"]
            check(
                selection["environmentID"] == staging["id"]
                and selection["steps"][0]["origin"] == server,
                "wrong staging plan",
            )
            check(preview["executionLimit"] == len(paths), "preview exceeds planned volume")
            run(*arguments("arguments", environmentID=dev["id"]), code=2, reject_before_review=True)
        elif name == "postman-request":
            run(
                *arguments("arguments", pointer=postman["requests"][2]["pointer"]),
                env=authorized,
                code=2,
                reject_before_review=True,
            )
        if name == "native-collection":
            options = ["--execution-limit", "2", "--continue-on-failure"]
            run(*arguments("arguments"), code=2, reject_before_review=True)
            explicit = json.loads(run(*arguments("previewArguments")).stdout)
            check(
                explicit["executionLimit"] == 2 and not explicit["stopOnFailure"], "explicit plan"
            )
            inputs["planID"] = explicit["planID"]
            options.pop()
            run(*arguments("arguments"), code=2, reject_before_review=True)
            options.append("--continue-on-failure")
        if name == "native-load":
            check(preview["concurrency"] == 2, "load concurrency")
            run(*arguments("arguments", count="4"), code=2, reject_before_review=True)
        if name == "native-request":
            request["url"] = server + "/unchecked"
            project.write_text(json.dumps(workspace), encoding="utf-8")
            run(*arguments("arguments"), code=2, reject_before_review=True)
            project.write_bytes(original)
        if name in ("native-request", "postman-request"):
            run(*arguments("arguments"), env=authorized, code=2)
            run(*arguments("arguments"), env=authorized, code=2, approve=False)
            # Even a harmless edit invalidates a pending approval for the reviewed bytes.
            path = inputs["file"]
            contents = path.read_bytes()
            try:
                run(
                    *arguments("arguments"),
                    env=authorized,
                    code=2,
                    approve=True,
                    before_reply=partial(path.write_bytes, contents + b"\n"),
                )
            finally:
                path.write_bytes(contents)
        check(len(calls) == before, f"{name} preview or rejected run sent traffic")
        result = json.loads(run(*arguments("arguments"), env=authorized, approve=True).stdout)
        check(
            result["kind"] == workflow["resultKind"] and result["schemaVersion"] == 1, "result type"
        )
        if name == "native-load":
            check(
                len(result["samples"]) == 3
                and all(
                    row["state"] == "passed" and row["status"] == 200 for row in result["samples"]
                ),
                "load outcomes",
            )
        else:
            check(result["passed"] and not result["cancelled"], f"{name} outcome")
        if not is_native:
            check(result["outcomes"][0]["source"] == pointer, "missing Postman outcome pointer")
        # Replaying identical arguments must still require a new human decision.
        run(*arguments("arguments"), env=authorized, code=2, approve=False)
        check(calls[before:] == paths, f"{name} executed unexpected requests")
    check(project.read_bytes() == original, "agent runs modified the project")
    workflow = workflows["native-request"]
    options = []
    inputs.update(file=project)
    workspace = json.loads(original)
    workspace["requests"][0]["expectedStatus"] = "201"
    project.write_text(json.dumps(workspace), encoding="utf-8")
    before = len(calls)
    inputs["planID"] = json.loads(run(*arguments("previewArguments")).stdout)["planID"]
    unsupported = json.loads(run(*arguments("previewArguments"), "--retries", "1").stdout)
    check("planID" not in unsupported and unsupported["planCheckUnavailable"], "missing guidance")
    run(*arguments("arguments"), "--dry-run", code=2, reject_before_review=True)
    run(
        *arguments("arguments"),
        "--output",
        saved.with_name("raw.dat"),
        code=2,
        reject_before_review=True,
    )
    run(*arguments("arguments"), "--server", server, code=2, reject_before_review=True)
    run(*arguments("arguments", planID="unknown"), code=2, reject_before_review=True)
    check(len(calls) == before, "unreviewed input caused a send")
    failed = json.loads(run(*arguments("arguments"), code=4, approve=True).stdout)
    (outcome,) = failed["outcomes"]
    check(
        not failed["passed"]
        and not failed["omittedOutcomes"]
        and outcome["requestID"] == item["id"]
        and outcome["state"] == "failed"
        and outcome["finding"]["status"] == 200
        and "201" in outcome["finding"]["summary"],
        "missing failure evidence",
    )
    check(calls[before:] == [FIRST], "failure investigation replayed a request")
    workspace["requests"][0]["bodyMode"] = "Binary file"
    project.write_text(json.dumps(workspace), encoding="utf-8")
    upload = json.loads(run(*arguments("previewArguments")).stdout)
    check("planID" not in upload and upload["planCheckUnavailable"], "upload was reviewable")
    check(calls[before:] == [FIRST], "upload preview sent a request")
    print(
        "PASS five agent workflows, single-use consent, stale plans, redaction and failure evidence"
    )


def verify(cli, folder, server, calls, waiting, release):
    environment = dict(os.environ)
    environment.pop(TOKEN_KEY, None)
    authorized = {**environment, TOKEN_KEY: TOKEN}

    def run(
        *args,
        code=0,
        env=environment,
        executable=cli,
        approve=None,
        before_reply=None,
        reject_before_review=False,
    ):
        if approve is not None or reject_before_review:
            check("--expect-plan" in args, "terminal fixture is only for reviewed runs")
            result = terminal_run([executable, *args], folder, env, approve, before_reply)
        else:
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
    verify_agent_preview(run, saved, server, calls)
    verify_agent_workflows(run, saved, source, server, calls, authorized)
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
