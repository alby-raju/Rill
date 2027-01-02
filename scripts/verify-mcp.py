"""Act as an MCP host against a disposable loopback API. No desktop or credentials needed."""

import argparse
import base64
import json
import os
import runpy
import select
import subprocess
import tempfile
import threading
import time
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from uuid import UUID, uuid4

LOOKUP = "/staging/customers/42"
ORDERS = "/staging/orders"
PRIVATE = ("private-header-marker", "private-query-marker", "synthetic-body-marker")

native_workspace = runpy.run_path(str(Path(__file__).with_name("agent-project-fixture.py")))[
    "workspace"
]


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def redacted(data, private=()):
    for marker in (*PRIVATE, *private):
        check(marker.encode() not in data, "private input or response in MCP output")


@contextmanager
def fixture(*, handle_lookup=None):
    calls = []
    redirect = threading.Event()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            path = self.path.partition("?")[0]
            calls.append(path)
            if handle_lookup is not None and path == LOOKUP:
                handle_lookup(self)
                return
            if redirect.is_set() and path == LOOKUP:
                self.send_response(302)
                self.send_header("Location", "/unreviewed")
            else:
                self.send_response({LOOKUP: 200, ORDERS: 202}.get(path, 404))
            body = b'{"private":"synthetic-body-marker"}'
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

        do_HEAD = do_GET

        def do_POST(self):
            calls.append(self.path)
            self.send_error(405)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as http:
        thread = threading.Thread(target=http.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{http.server_port}", calls, redirect
        finally:
            http.shutdown()
            thread.join(timeout=5)


class Client:
    """Separate JSON-RPC request IDs from Rill review IDs and server elicitation IDs."""

    def __init__(self, process, version, private=()):
        self.process = process
        self.version = version
        self.private = private
        self.timeout = 15
        self.sequence = 0
        self.buffer = b""

    def send_raw(self, frame):
        self.process.stdin.write(frame + b"\n")
        self.process.stdin.flush()

    def send(self, **message):
        self.send_raw(json.dumps({"jsonrpc": "2.0", **message}).encode())

    def receive(self):
        deadline = time.monotonic() + self.timeout
        stream = self.process.stdout
        while b"\n" not in self.buffer:
            remaining = max(deadline - time.monotonic(), 0)
            check(select.select([stream], [], [], remaining)[0], "timed out reading MCP frame")
            data = os.read(stream.fileno(), 65536)
            check(data, "MCP server exited before sending a response")
            self.buffer += data
            check(len(self.buffer) < 2 * 1024 * 1024, "unexpected MCP output volume")
        raw, _, self.buffer = self.buffer.partition(b"\n")
        redacted(raw, self.private)
        message = json.loads(raw)
        check(message["jsonrpc"] == "2.0", "non-RPC output on stdout")
        return message

    def start(self, method, **params):
        self.sequence += 1
        self.send(id=self.sequence, method=method, params=params)
        return self.sequence

    def response(self, request):
        message = self.receive()
        check(message.get("id") == request, f"unexpected response or prompt for request {request}")
        return message

    def rpc(self, method, **params):
        return self.response(self.start(method, **params))

    def tool_result(self, request, *, failed=False):
        message = self.response(request)
        if "error" in message:
            check(failed and message["error"]["code"] == -32602, "unexpected protocol error")
            return None
        result = message["result"]
        check(result["isError"] is failed, f"unexpected outcome for request {request}")
        content = result["content"]
        check(len(content) == 1 and content[0]["type"] == "text", "missing text fallback")
        parsed = json.loads(content[0]["text"])
        if self.version >= "2025-06-18":
            check(result["structuredContent"] == parsed, "text and structured results disagree")
        else:
            check("structuredContent" not in result, "legacy client received structured content")
        return parsed

    def call(self, name, /, *, failed=False, **arguments):
        request = self.start("tools/call", name=name, arguments=arguments)
        return self.tool_result(request, failed=failed)

    def review(self, name, **arguments):
        ticket = self.call(name, **arguments)["reviewID"]
        UUID(ticket)
        return ticket

    def check_form(self, question, tool):
        titles = {
            "open_spec": "Load this API spec",
            "execute_request": "Send this request once",
            "execute_requests": "Send these requests once",
            "run_collection": "Send these requests once",
            "run_load_test": "Start this load test once",
            "check_path_value": "Compare saved paths offline",
            "save_draft": "Save this request locally",
            "create_mock": "Create this mock",
            "update_mock": "Update this mock",
            "configure_route": "Configure this route",
            "move_mock_route": "Move this route",
            "delete_mock_route": "Delete this route",
            "start_mock": "Start this mock",
            "restart_mock": "Restart this mock",
            "reset_mock": "Reset this mock",
            "stop_mock": "Stop this mock",
            "delete_mock": "Delete this mock",
        }
        check(question.get("method") == "elicitation/create", "expected a fresh form")
        params = question["params"]
        schema = params["requestedSchema"]
        field = schema["properties"]["confirmed"]
        check(
            params.get("mode") == ("form" if self.version == "2025-11-25" else None)
            and schema["required"] == ["confirmed"]
            and set(schema["properties"]) == {"confirmed"}
            and field["type"] == "boolean"
            and field["default"] is False
            and field["title"] == titles[tool],
            f"{tool} must explain the action and default to no",
        )

    def prompt(self, name, ticket, origin):
        request = self.start("tools/call", name=name, arguments={"reviewID": ticket})
        question = self.receive()
        self.check_form(question, name)
        check(origin in question["params"]["message"], "approval omitted destination")
        return request, question["id"]

    def answer(self, prompt, *, action="accept", confirmed=True):
        answer = {"action": action}
        if action == "accept":
            answer["content"] = {"confirmed": confirmed}
        self.send(id=prompt, result=answer)


@contextmanager
def session(
    cli,
    project,
    *,
    forms=True,
    version="2025-11-25",
    native=False,
    private=(),
    spec=False,
    api=False,
    options=(),
    env=None,
):
    arguments = (
        [cli, "mcp", "--api"] if api else [cli, "mcp", "--spec" if spec else "--project", project]
    )
    arguments.extend(options)
    if native:
        arguments.append("--native-approval")
    with subprocess.Popen(
        arguments,
        cwd=project.parent,
        env=env,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    ) as process:
        try:
            client = Client(process, version, private)
            early = client.rpc("tools/list")
            check(early["error"]["code"] == -32002, "tools available before initialization")
            form_capability = {"form": {}} if version == "2025-11-25" else {}
            result = client.rpc(
                "initialize",
                protocolVersion=version,
                capabilities={"elicitation": form_capability} if forms else {},
                clientInfo={"name": "rill-loopback-fixture", "version": "1"},
            )["result"]
            check(result["protocolVersion"] == version, "wrong protocol version")
            check("tools" in result["capabilities"], "tool capability not advertised")
            instructions = result["instructions"]
            approval = (
                "confirmation form" if forms else "native Mac" if native else "--native-approval"
            )
            check(
                "list_targets" in instructions
                and "reviewID" in instructions
                and approval in instructions,
                "missing discovery or negotiated approval guidance",
            )
            check(client.rpc("tools/list")["error"]["code"] == -32002, "skipped initialized")
            client.send(method="notifications/initialized")
            yield client
            process.stdin.close()
            check(process.wait(timeout=5) == 0, "unclean MCP shutdown")
            check(not client.buffer and not process.stdout.read(), "unsolicited stdout")
            redacted(process.stderr.read(), private)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()


def verify_native(cli, project, origin, calls, redirect):
    workspace = native_workspace(origin)
    lookup = workspace["requests"][0]
    lookup["url"] += "?opaque=private-query-marker"
    lookup["headers"] = [
        dict(id=str(uuid4()), name="X-Fixture", value="{{masked_header}}", enabled=True)
    ]
    for environment in workspace["environments"]:
        environment["variables"].append(
            dict(
                id=str(uuid4()),
                name="masked_header",
                value="private-header-marker",
                enabled=True,
                isMasked=True,
            )
        )
    original = json.dumps(workspace).encode()
    project.write_bytes(original)
    with session(cli, project) as client:
        client.send_raw(b'{"jsonrpc":"2.0","id":-1,"method":"ping","method":"ping"}')
        check(client.receive()["error"]["code"] == -32700, "duplicate keys bypassed validation")
        check(client.rpc("unknown")["error"]["code"] == -32601, "unknown method accepted")
        tools = client.rpc("tools/list")["result"]["tools"]
        names = {item["name"] for item in tools}
        check(
            {
                "list_targets",
                "preview_request",
                "preview_collection",
                "preview_load_test",
                "execute_request",
                "run_collection",
                "run_load_test",
                "cancel_plan",
            }
            <= names
            and "approve" not in names,
            "native tool discovery",
        )
        targets = client.call("list_targets")
        staging = next(env for env in targets["environments"] if env["name"] == "Staging")
        request = next(row for row in targets["requests"] if row["name"] == "Customer lookup")
        selection = dict(requestID=request["id"], environmentID=staging["id"])

        def preview():
            return client.review("preview_request", **selection)

        client.call("list_targets", failed=True, project="private-query-marker")
        missing = client.call("preview_request", failed=True, requestID=request["id"])
        check(missing["recovery"] == "listTargets", "no recovery for missing environment")
        client.call("preview_request", failed=True, **selection, approved=True)
        client.call("execute_request", failed=True, reviewID=str(uuid4()))
        client.call(
            "preview_load_test",
            failed=True,
            **selection,
            count=True,
            concurrency=1,
            rampMilliseconds=0,
        )
        # Neither host nor transport should round an out-of-schema fractional count to one.
        args = dict(**selection, count="fraction", concurrency=1, rampMilliseconds=0)
        frame = json.dumps(
            dict(
                jsonrpc="2.0",
                id="decimal",
                method="tools/call",
                params=dict(name="preview_load_test", arguments=args),
            )
        ).encode()
        client.send_raw(
            frame.replace(b'"fraction"', b"1.0000000000000000000000000000000000000000001")
        )
        client.tool_result("decimal", failed=True)

        for wrong_tool, extra in (("run_collection", {}), ("execute_request", {"approved": True})):
            ticket = preview()
            client.call(wrong_tool, reviewID=ticket, failed=True, **extra)
            client.call("execute_request", reviewID=ticket, failed=True)
        ticket = preview()
        client.call("cancel_plan", reviewID=ticket)
        client.call("execute_request", failed=True, reviewID=ticket)
        pending = [preview() for _ in range(9)]
        expired = client.call("execute_request", failed=True, reviewID=pending[0])
        check(expired["recovery"] == "previewAgain", "oldest review was not evicted")
        client.call("cancel_plan", reviewID=pending[1])
        stale = None
        for decision, expected in (
            ({"action": "decline"}, "declined"),
            ({"confirmed": False}, "declined"),
            ({"action": "cancel"}, "dismissed"),
            ({"confirmed": 1}, "unavailable"),
            ({}, "unavailable"),
        ):
            ticket = preview()
            run, prompt = client.prompt("execute_request", ticket, origin)
            check(client.rpc("ping")["result"] == {}, "MCP blocked during confirmation")
            if decision:
                client.answer(prompt, **decision)
            else:
                check(stale != prompt, "reused elicitation ID")
                client.answer(stale)
            stale = prompt
            denied = client.tool_result(run, failed=True)
            check(denied["code"] == "denied" and denied["recovery"] == "stop", "approval refusal")
            check(denied["confirmation"] == expected, "confirmation reason was lost")
            blocked = client.call("execute_request", reviewID=ticket, failed=True)
            check(blocked["code"] == "expired", "replayed review was not consumed")

        # An accept without exactly one boolean must never authorize the send.
        for response in (
            {"result": {"action": "accept", "content": {}}},
            {"result": {"action": "accept", "content": {"confirmed": "true"}}},
            {"result": {"action": "accept", "content": {"confirmed": True, "extra": True}}},
            {"error": {"code": -32603, "message": "Form unavailable"}},
        ):
            ticket = preview()
            run, prompt = client.prompt("execute_request", ticket, origin)
            client.send(id=prompt, **response)
            denied = client.tool_result(run, failed=True)
            check(
                denied["confirmation"] == "unavailable" and denied["recovery"] == "stop",
                "invalid confirmation should fail closed",
            )
            replay = client.call("execute_request", reviewID=ticket, failed=True)
            check(replay["code"] == "expired" and not calls, "invalid response allowed a run")

        # A lost mock can be inspected in this session without discarding unrelated previews.
        unaffected = preview()
        mock = client.call("preview_request", failed=True, mockID=str(uuid4()), **selection)
        check(
            mock["recovery"] == "inspectMock" and "reconnect" not in mock["message"],
            "missing mock prompted a project reconnect",
        )
        check(client.call("cancel_plan", reviewID=unaffected)["cancelled"], "lost sibling review")

        # A revision conflict during confirmation invalidates every outstanding review.
        sibling = preview()
        ticket = preview()
        run, prompt = client.prompt("execute_request", ticket, origin)
        project.write_bytes(original + b"\n")
        client.answer(prompt)
        changed = client.tool_result(run, failed=True)
        check(
            changed["code"] == "changed"
            and changed["recovery"] == "reloadProject"
            and "reconnect the Rill MCP server" in changed["message"]
            and "list_targets cannot reload" in changed["message"]
            and "fresh approval" in changed["message"]
            and "No requests sent" in changed["message"],
            "stale confirmation did not explain how to reconnect and review the destination",
        )
        project.write_bytes(original)
        for old in (ticket, sibling):
            blocked = client.call("execute_request", reviewID=old, failed=True)
            check(blocked["code"] == "expired", "restored project revived a review")
        check(not calls, "rejected, changed, or unapproved plans sent traffic")

        ticket = preview()
        run, prompt = client.prompt("execute_request", ticket, origin)
        # An overlapping submission must neither replace the form nor queue a second send.
        unknown = client.rpc("tools/call", name="unknown", arguments={})
        check(unknown["error"]["code"] == -32602, "busy session hid an invalid tool")
        duplicate = client.call("execute_request", reviewID=ticket, failed=True)
        check(
            duplicate["code"] == "busy" and duplicate["recovery"] == "waitForTool" and not calls,
            "overlap disturbed pending execution",
        )
        client.answer(prompt)
        result = client.tool_result(run)
        check(result["kind"] == "rill.run-result" and result["passed"], "single request failed")
        replay = client.call("execute_request", reviewID=ticket, failed=True)
        check(
            replay["code"] == "expired" and replay["recovery"] == "previewAgain",
            "completed review did not require a fresh preview",
        )
        check(calls == [LOOKUP], "approval was not single-use")

        group = client.review(
            "preview_collection", collectionID=request["collectionID"], environmentID=staging["id"]
        )
        run, prompt = client.prompt("run_collection", group, origin)
        client.answer(prompt)
        result = client.tool_result(run, failed=True)
        check(result["kind"] == "rill.run-result" and not result["passed"], "lost failure")
        orders = next(row for row in targets["requests"] if row["name"] == "Customer orders")
        failed = [row for row in result["outcomes"] if row["state"] == "failed"]
        check(
            len(failed) == 1
            and failed[0]["requestID"] == orders["id"]
            and failed[0]["finding"]["status"] == 202
            and "expected 200" in failed[0]["finding"]["summary"],
            "agent needs the failing selector, observed status and expected status",
        )
        check(calls == [LOOKUP, LOOKUP, ORDERS], "wrong collection or environment")

        count = 20
        load = client.review(
            "preview_load_test", **selection, count=count, concurrency=2, rampMilliseconds=0
        )
        run, prompt = client.prompt("run_load_test", load, origin)
        client.answer(prompt)
        result = client.tool_result(run)
        check(
            result["kind"] == "rill.load-result"
            and result["passed"]
            and len(result["samples"]) == count
            and all(sample["status"] == 200 for sample in result["samples"]),
            "missing successful customer load samples",
        )
        check(calls[3:] == [LOOKUP] * count, "wrong load count")
        before_redirect = len(calls)

        redirect.set()
        run, prompt = client.prompt("execute_request", preview(), origin)
        client.answer(prompt)
        client.tool_result(run, failed=True)
        redirect.clear()
        check(calls[before_redirect:] == [LOOKUP], "followed unapproved redirect")

        run, prompt = client.prompt("execute_request", preview(), origin)
        client.send(method="notifications/cancelled", params={"requestId": run})
        client.answer(prompt)
        check(client.rpc("ping")["result"] == {}, "late answer revived cancelled request")

    for version in ("2025-11-25", "2025-03-26", "2024-11-05"):
        with session(cli, project, forms=False, version=version) as client:
            ticket = client.review("preview_request", **selection)
            blocked = client.call("execute_request", reviewID=ticket, failed=True)
            check(blocked["code"] == "unavailable", "no recovery for missing host form support")
            ticket = client.review("preview_request", **selection)
    with session(cli, project) as client:
        client.call("execute_request", reviewID=ticket, failed=True)
        client.prompt("execute_request", client.review("preview_request", **selection), origin)
        # Close stdin with confirmation pending. The process must terminate without a send.
    # With both mechanisms available the host form is final. No fallback on dismissal.
    with session(cli, project, native=True) as client:
        ticket = client.review("preview_request", **selection)
        run, prompt = client.prompt("execute_request", ticket, origin)
        client.answer(prompt, action="cancel")
        result = client.tool_result(run, failed=True)
        check(result["confirmation"] == "dismissed", "host dismissal was lost")
        client.answer(prompt)
        check(client.rpc("ping")["result"] == {}, "late approval after dismissal")
        check(
            client.call("execute_request", reviewID=ticket, failed=True)["code"] == "expired",
            "dismissed review revived",
        )

    # Negotiate only. Native dialog acceptance requires a person at the Mac.
    with session(cli, project, forms=False, native=True):
        pass
    check(len(calls) == before_redirect + 1, "cancel, missing host support or EOF sent traffic")
    check(project.read_bytes() == original, "agent runs changed project bytes")


def verify_changed_origin(cli, project, origin, calls):
    """An external Staging edit invalidates all outstanding previews before confirmation."""
    before = len(calls)
    workspace = native_workspace(origin)
    staging = next(env for env in workspace["environments"] if env["name"] == "Staging")
    selection = dict(requestID=workspace["requests"][0]["id"], environmentID=staging["id"])
    original = json.dumps(workspace).encode()
    project.write_bytes(original)
    with fixture() as (other, redirected, _), session(cli, project) as client:
        first = client.call("preview_request", **selection)
        check(origin in first["summary"] and other != origin, "wrong origin before edit")
        second = client.review("preview_request", **selection)
        staging["variables"][0]["value"] = other + "/staging"
        project.write_text(json.dumps(workspace), encoding="utf-8")
        changed = client.call("execute_request", reviewID=first["reviewID"], failed=True)
        check(
            changed["code"] == "changed" and changed["recovery"] == "reloadProject",
            "changed origin did not require a reload",
        )
        check(other not in changed["message"], "new destination leaked through the stale review")
        # Restoring the file must not resurrect either preview.
        project.write_bytes(original)
        for ticket in (first["reviewID"], second):
            replay = client.call("execute_request", reviewID=ticket, failed=True)
            check(replay["code"] == "expired", "restoring the old bytes revived a stale review")
    check(len(calls) == before and not redirected, "stale approval reached an origin")


def verify_active_cancellation(cli, project):
    """Cancel a real in-flight GET, keeping the session open to distinguish cancellation from EOF."""
    started = threading.Event()
    disconnected = threading.Event()

    def hold(handler):
        connection = handler.connection
        connection.settimeout(10)
        started.set()
        try:
            if connection.recv(1) == b"":
                disconnected.set()
        except ConnectionResetError:
            disconnected.set()

    with fixture(handle_lookup=hold) as (origin, calls, _):
        workspace = native_workspace(origin)
        workspace["requests"][0]["timeout"] = 30
        original = json.dumps(workspace).encode()
        project.write_bytes(original)
        with session(cli, project) as client:
            plan = client.call(
                "preview_collection",
                collectionID=workspace["collections"][0]["id"],
                environmentID=workspace["environments"][1]["id"],
            )
            check(plan["plan"]["baseSteps"] == 2, "expected two steps before cancellation")
            ticket = plan["reviewID"]
            run, prompt = client.prompt("run_collection", ticket, origin)
            client.answer(prompt)
            check(started.wait(5), "first GET did not reach the service")
            client.send(method="notifications/cancelled", params={"requestId": run})
            check(disconnected.wait(5), "cancellation left the first GET running")
            check(client.rpc("ping")["result"] == {}, "MCP failed to respond after cancellation")
            # The peer may observe socket close just before the actor clears the active tool.
            deadline = time.monotonic() + 3
            while True:
                result = client.rpc("tools/call", name="list_targets", arguments={})["result"]
                data = result["structuredContent"]
                if not result["isError"]:
                    check(len(data["requests"]) == 2, "session lost its project")
                    break
                check(data["code"] == "busy" and time.monotonic() < deadline, "session stayed busy")
            replay = client.call("run_collection", reviewID=ticket, failed=True)
            check(replay["code"] == "expired", "cancelled review remained usable")
        check(calls == [LOOKUP], "cancelled collection retried or dispatched a later step")
        check(project.read_bytes() == original, "cancelled run edited the project")


def verify_early_disconnect(cli, project):
    """A transport retry can send several physical requests inside one reported attempt."""
    methods = []

    def disconnect(handler):
        methods.append(handler.command)
        # Accept the request and close without writing even a status line.
        handler.close_connection = True

    with fixture(handle_lookup=disconnect) as (origin, calls, _):
        for method in ("GET", "HEAD"):
            calls.clear()
            methods.clear()
            workspace = native_workspace(origin)
            workspace["requests"][0]["method"] = method
            project.write_text(json.dumps(workspace), encoding="utf-8")
            with session(cli, project) as client:
                review = client.call(
                    "preview_collection",
                    collectionID=workspace["collections"][0]["id"],
                    environmentID=workspace["environments"][1]["id"],
                )
                plan = review["plan"]
                check(
                    plan["retries"] == 0 and plan["stopOnFailure"] and plan["baseSteps"] == 2,
                    "expected a two-step run with retries disabled",
                )
                run, prompt = client.prompt("run_collection", review["reviewID"], origin)
                client.answer(prompt)
                result = client.tool_result(run, failed=True)
            check(
                calls == [LOOKUP] and methods == [method],
                f"{method} disconnect sent {len(calls)} requests instead of one lookup",
            )
            check(
                not result["passed"]
                and result["attempts"] == 1
                and [row["state"] for row in result["outcomes"]] == ["failed", "notRun"]
                and result["outcomes"][0]["finding"]["code"] == "outcomeUnknown",
                f"{method} disconnect must report the unknown outcome and skip orders",
            )


def verify_restrictions(cli, project, origin, calls):
    before = len(calls)
    workspace = native_workspace(origin)
    item = workspace["requests"][0]
    env = workspace["environments"][1]
    env["variables"][0].update(value="{{hidden}}")
    env["variables"].append(
        dict(id=str(uuid4()), name="hidden", value=origin, enabled=True, isMasked=True)
    )
    project.write_text(json.dumps(workspace), encoding="utf-8")
    with session(cli, project) as client:
        error = client.call(
            "preview_request", failed=True, requestID=item["id"], environmentID=env["id"]
        )
        check(error["code"] == "unsupported" and origin not in str(error), "masked destination")

    workspace.update(environments=[], selectedEnvironmentID=None)
    item.update(url=origin + LOOKUP, method="POST")
    project.write_text(json.dumps(workspace), encoding="utf-8")
    with session(cli, project) as client:
        tools = {row["name"]: row for row in client.rpc("tools/list")["result"]["tools"]}
        schema = tools["preview_request"]["inputSchema"]
        check(schema["required"] == ["requestID"], "unavailable environment advertised")
        preview = client.call("preview_request", requestID=item["id"])
        check(
            "POST" in preview["summary"] and "Environment none" in preview["summary"],
            "method review",
        )
        client.call("cancel_plan", reviewID=preview["reviewID"])
        error = client.call(
            "preview_load_test",
            failed=True,
            requestID=item["id"],
            count=2,
            concurrency=1,
            rampMilliseconds=0,
        )
        check(error["code"] == "unsupported", "POST load test accepted")
    check(len(calls) == before, "preview sent traffic")


def verify_ambiguous_lookup(cli, project, origin, calls):
    """Only a specific ID selects a request. An invalid edit must not yield a fallback plan."""
    before = len(calls)
    data = native_workspace(origin)
    lookup, other = data["requests"]
    other.update(name=lookup["name"])
    original = json.dumps(data).encode()
    project.write_bytes(original)
    with session(cli, project) as client:
        targets = client.call("list_targets")
        matches = [row for row in targets["requests"] if row["name"] == lookup["name"]]
        check({row["id"] for row in matches} == {lookup["id"], other["id"]}, "lost a namesake")
        check(
            targets["inputs"] == []
            and targets["moreInputs"] is False
            and "without checking paths" in targets["inputGuidance"],
            "empty inventory must explain when an override is unavailable",
        )
        env = data["environments"][1]["id"]
        client.call("preview_request", requestID=lookup["name"], environmentID=env, failed=True)
        selection = dict(requestID=lookup["id"], environmentID=env)
        region = dict(requestID=lookup["id"], location="query", name="region", value="west")
        error = client.call("preview_request", failed=True, inputs=[region], **selection)
        check(
            error["code"] == "inputUnavailable"
            and error["requestID"] == lookup["id"]
            and error["inputs"] == []
            and "check_path_value" not in error["message"]
            and "reviewID" not in error,
            "unsupported region yielded a plan or the wrong request",
        )
        review = client.call("preview_request", **selection)
        steps = review["plan"]["selection"]["steps"]
        check([step["requestID"] for step in steps] == [lookup["id"]], "wrong lookup selected")
        client.call("cancel_plan", reviewID=review["reviewID"])
    check(
        len(calls) == before and project.read_bytes() == original, "offline selection changed state"
    )


def verify_identity_review(cli, project, origin, calls):
    """An unresolved synthetic reference is enough to review and decline mTLS."""
    before = len(calls)
    target = origin.replace("http://", "https://")
    workspace = native_workspace(target)
    profile_id = str(uuid4()).upper()
    marker = base64.b64encode(b"private-header-marker").decode()
    workspace["tlsProfiles"] = [
        dict(
            id=profile_id,
            name="Synthetic identity",
            mode="System trust",
            includeSystemRoots=True,
            anchors=[],
            requiresClientIdentity=True,
            identityReference=marker,
        )
    ]
    for item in workspace["requests"]:
        item["tlsProfileID"] = profile_id
    selection = dict(
        collectionID=workspace["collections"][0]["id"],
        environmentID=workspace["environments"][1]["id"],
    )
    project.write_text(json.dumps(workspace), encoding="utf-8")
    with session(cli, project) as client:
        preview = client.call("preview_collection", **selection)
        check(
            "client identity from Keychain" in preview["summary"]
            and f"Rill TLS profile {profile_id}" in preview["summary"]
            and marker not in json.dumps(preview),
            "mTLS review must name the profile and omit the local identity reference",
        )
        run, prompt = client.prompt("run_collection", preview["reviewID"], target)
        client.answer(prompt, action="decline")
        check(client.tool_result(run, failed=True)["code"] == "denied", "mTLS refusal")
        replay = client.call("run_collection", reviewID=preview["reviewID"], failed=True)
        check(replay["code"] == "expired", "mTLS approval replay")

    # An unavailable identity on the second step must prevent even the first
    # write. This synthetic persistent reference cannot name an actual key.
    first = workspace["requests"][0]
    first.update(method="POST", url=origin + LOOKUP)
    del first["tlsProfileID"]
    project.write_text(json.dumps(workspace), encoding="utf-8")
    with session(cli, project, private=(marker,)) as client:
        ticket = client.review("preview_collection", **selection)
        run, prompt = client.prompt("run_collection", ticket, target)
        client.answer(prompt)
        result = client.tool_result(run, failed=True)
        check(
            result["code"] == "identityUnavailable"
            and result["requestID"] == workspace["requests"][1]["id"]
            and result["requestsSent"] == 0
            and "Step 2" in result["message"]
            and "No requests sent" in result["message"]
            and len(calls) == before,
            "identity lookup lost the failing step or the dispatch boundary",
        )
    first.update(method="GET", url="{{base_url}}/customers/42", tlsProfileID=profile_id)
    workspace["requests"][1]["url"] = "https://localhost:1/orders"
    project.write_text(json.dumps(workspace), encoding="utf-8")
    with session(cli, project) as client:
        denied = client.call("preview_collection", failed=True, **selection)
        check(denied["code"] == "unsupported", "shared identity across origins")
    check(len(calls) == before, "mTLS preview or refusal sent a request")


def verify_postman(cli, project, origin, calls):
    before = len(calls)
    item = {"name": "Lookup", "request": {"method": "GET", "url": origin + LOOKUP}}
    source = {
        "info": {
            "name": "Customers",
            "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
        },
        "item": [{"name": "Customers", "item": [item]}],
    }
    project.write_text(json.dumps(source), encoding="utf-8")
    with session(cli, project, version="2025-06-18") as client:
        tools = client.rpc("tools/list")["result"]["tools"]
        check(not any("load_test" in item["name"] for item in tools), "Postman load advertised")
        targets = client.call("list_targets")
        for preview, execute, key in (
            ("preview_request", "execute_request", "requests"),
            ("preview_collection", "run_collection", "collections"),
        ):
            pointer = targets[key][0]["pointer"]
            ticket = client.review(preview, pointer=pointer)
            run, prompt = client.prompt(execute, ticket, origin)
            client.answer(prompt)
            result = client.tool_result(run)
            check(result["outcomes"][0]["source"] == "/item/0/item/0", "lost Postman pointer")
    check(calls[before:] == [LOOKUP, LOOKUP], "wrong Postman selection")


def verify_spec(cli, path):
    calls = []

    class Service(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            calls.append((self.path, self.rfile.read(int(self.headers["Content-Length"]))))
            body = b'{"count":"wrong-type-marker"}' if len(calls) == 1 else b'{"count":4}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Service) as http:
        thread = threading.Thread(target=http.serve_forever, daemon=True)
        thread.start()
        origin = f"http://127.0.0.1:{http.server_port}"
        spec = {
            "openapi": "3.0.3",
            "info": {"title": "Inventory"},
            "servers": [{"url": origin}],
            "components": {"securitySchemes": {"token": {"type": "http", "scheme": "bearer"}}},
            "paths": {
                "/stock": {
                    "post": {
                        "operationId": "createStock",
                        "parameters": [
                            {
                                "name": "tags",
                                "in": "query",
                                "style": "pipeDelimited",
                                "schema": {"type": "array", "items": {"type": "string"}},
                            }
                        ],
                        "requestBody": {
                            "required": True,
                            "content": {
                                "application/json": {
                                    "example": {"value": "synthetic-body-marker"},
                                    "schema": {"type": "object"},
                                }
                            },
                        },
                        "responses": {
                            "200": {
                                "description": "OK",
                                "content": {
                                    "application/json": {
                                        "example": {"count": 4},
                                        "schema": {
                                            "type": "object",
                                            "required": ["count"],
                                            "properties": {"count": {"type": "integer"}},
                                        },
                                    }
                                },
                            }
                        },
                    }
                },
                "/secure": {
                    "get": {
                        "operationId": "secure",
                        "security": [{"token": []}],
                        "responses": {"204": {"description": "OK"}},
                    }
                },
            },
        }
        original = json.dumps(spec).encode()
        path.write_bytes(original)
        try:
            with session(cli, path, spec=True, private=("wrong-type-marker",)) as client:
                names = {tool["name"] for tool in client.rpc("tools/list")["result"]["tools"]}
                check(
                    names
                    == {
                        "list_targets",
                        "check_example",
                        "forget_sign_in",
                        "preview_requests",
                        "execute_requests",
                        "preview_request",
                        "execute_request",
                        "cancel_plan",
                        "reload_project",
                        "findings",
                    },
                    "unexpected spec tools",
                )
                page = client.call("list_targets")
                targets = {row["name"]: row for row in page["requests"]}
                check(page["summary"]["warnings"] == 1, "missing optional parameter warning")
                check(not targets["createStock"]["queryInputs"], "disabled input offered")
                client.call(
                    "preview_request",
                    requestID=targets["createStock"]["requestID"],
                    query={"tags": "ignored"},
                    failed=True,
                )
                check(targets["secure"]["authenticationRequired"], "lost auth requirement")
                client.call(
                    "preview_request", requestID=targets["secure"]["requestID"], failed=True
                )
                request_id = targets["createStock"]["requestID"]
                check(targets["createStock"]["bodySource"] == "example", "lost example provenance")
                offline = client.call("check_example", requestID=request_id)
                check(offline["passed"] and not offline["sendsRequests"], "offline example check")
                client.call("preview_request", requestID=request_id, url=origin, failed=True)
                ticket = client.review("preview_request", requestID=request_id)
                client.call("cancel_plan", reviewID=ticket)
                client.call("execute_request", reviewID=ticket, failed=True)
                check(not calls, "spec setup or cancellation sent a request")
                for failed in (True, False):
                    ticket = client.review("preview_request", requestID=request_id)
                    req, form = client.prompt("execute_request", ticket, origin)
                    client.answer(form)
                    result = client.tool_result(req, failed=failed)
                    check(result["passed"] is not failed, "HTTP 200 schema verdict")
                    finding = result["outcomes"][0]["finding"]
                    check(
                        ("count expected integer" in finding["summary"]) == failed, "schema detail"
                    )
                    saved = client.call("findings", reviewID=ticket)
                    check(saved["outcomes"][0]["finding"] == finding, "lost finding on follow-up")
                    client.call("execute_request", reviewID=ticket, failed=True)
                check(path.read_bytes() == original, "MCP edited the spec")
                for missing in (False, True):
                    ticket = client.review("preview_request", requestID=request_id)
                    if missing:
                        path.unlink()
                    else:
                        path.write_bytes(original + b" ")
                    cleared = client.call("forget_sign_in")
                    check(
                        cleared["clearedSessionSignIns"]
                        and cleared["clearedReviews"]
                        and not cleared["sendsRequests"],
                        "sign-out depended on the current spec",
                    )
                    path.write_bytes(original)
                    client.call("execute_request", reviewID=ticket, failed=True)
                ticket = client.review("preview_request", requestID=request_id)
                req, form = client.prompt("execute_request", ticket, origin)
                path.write_bytes(original + b" ")
                client.answer(form)
                client.tool_result(req, failed=True)
                client.call("reload_project")
                client.call("preview_request", requestID=request_id, failed=True)
                check(
                    len(calls) == 2
                    and all(
                        url == "/stock" and json.loads(body) == {"value": "synthetic-body-marker"}
                        for url, body in calls
                    ),
                    "spec traffic or example changed",
                )
        finally:
            http.shutdown()
            thread.join(timeout=5)


def load_remote(client, origin, *, denied=False, **args):
    request = client.start("tools/call", name="open_spec", arguments=args)
    prompt = client.receive()
    client.check_form(prompt, "open_spec")
    check(origin in prompt["params"]["message"], "download approval omitted destination")
    client.answer(prompt["id"], confirmed=not denied)
    return client.tool_result(request, failed=denied)


def send_example(client, origin, request_id, **args):
    ticket = client.review("preview_request", requestID=request_id, **args)
    request, form = client.prompt("execute_request", ticket, origin)
    client.answer(form)
    result = client.tool_result(request)
    check(result["passed"], "reviewed API call failed")
    client.call("execute_request", reviewID=ticket, failed=True)
    return result


def verify_setup(cli, root):
    folder = root / "Team's API tests"
    command = [cli, "mcp", "--setup", "--folder", folder]
    system = dict(os.environ, RILL_MCP_TOKEN=PRIVATE[0])
    output = subprocess.check_output(command, env=system)
    check(b"bob chat" in output and b"ChatGPT" in output, "missing client steps")
    redacted(output)
    bob = folder / ".bob/mcp.json"
    desktop = folder / ".codex/config.toml"
    contents = [p.read_bytes() for p in (bob, desktop)]
    redacted(b"".join(contents))
    entry = json.loads(contents[0])["mcpServers"]["rill"]
    lines = contents[1].decode().splitlines()
    check(lines[0] == "[mcp_servers.rill]", "wrong desktop project")
    table = dict(line.split(" = ", 1) for line in lines[1:])
    check({k: json.loads(v) for k, v in table.items()} == entry, "different launch options")
    check(
        entry == {"command": str(cli), "args": ["mcp", "--api", "--native-approval"]},
        "unsafe defaults",
    )
    with session(entry["command"], folder / "unused", api=True, native=True) as client:
        names = {tool["name"] for tool in client.rpc("tools/list")["result"]["tools"]}
        check({"open_spec", "preview_requests", "execute_requests"} <= names, "no API tools")
    subprocess.check_output(command)
    desktop.write_text("# user settings")
    for args in (
        [],
        ["--auth", "bearer"],
        ["--server", "https://user:secret@example.invalid"],
        ["--ca", bob],
    ):
        run = subprocess.run([*command, *args], capture_output=True)
        check(run.returncode == 2, "conflicting or invalid setup accepted")
        check(
            desktop.read_text() == "# user settings" and bob.read_bytes() == contents[0],
            "setup overwrote settings",
        )
        check(b"secret@" not in run.stderr, "setup echoed credentials")
    alias = root / "alias"
    alias.symlink_to(folder)
    check(
        subprocess.run([*command[:-1], alias], capture_output=True).returncode == 2,
        "followed symlink",
    )
    if os.getenv("RILL_TEST_TLS_URL"):
        private = root / "Private"
        ca = Path(os.environ["RILL_TEST_TLS_DIR"]) / "ca.pem"
        origin = os.environ["RILL_TEST_TLS_URL"]
        subprocess.check_output([*command[:-1], private, "--server", origin + "/app", "--ca", ca])
        args = json.loads((private / ".bob/mcp.json").read_bytes())["mcpServers"]["rill"]["args"]
        check(args[-4:] == ["--server", origin, "--ca", str(ca)], "private trust binding")
        # Use the generated connection for discovery and consent. No local sign-in is
        # expected until a user accepts a run. Exercise dispatch with a synthetic host token.
        for signed_in in (False, True):
            token = "fixture-issued-token"
            binding = ["--auth", "bearer", "--scheme", "staff"] if signed_in else []
            with session(
                cli,
                private / "unused",
                api=True,
                native=True,
                options=[*args[3:], *binding],
                env=dict(os.environ, RILL_MCP_TOKEN=token) if signed_in else None,
                private=(token,),
            ) as client:
                load_remote(client, origin, url=origin + "/mcp-app", mode="application")
                rows = {
                    r["name"]: {"requestID": r["requestID"]}
                    for r in client.call("list_targets")["requests"]
                }
                client.call(
                    "preview_requests", requests=[rows["summary"], rows["another"]], failed=True
                )
                checks = [rows[name] for name in ("public", "summary", "delivery")]
                review = client.call("preview_requests", requests=checks)
                message = review["summary"]
                check(
                    "private CA" in message and "staff" in message and "public" in message,
                    "review did not identify trust and sign-in",
                )
                request, form = client.prompt("execute_requests", review["reviewID"], origin)
                client.answer(form, confirmed=signed_in)
                result = client.tool_result(request, failed=not signed_in)
                if signed_in:
                    check(
                        result["passed"] and result["attempts"] == 3,
                        "one sign-in across application checks",
                    )
                else:
                    check(result["code"] == "denied", "sign-in before approval")


def verify_groups(cli, path):
    calls = []
    spec = {"openapi": "3.0.3", "paths": {}}

    class Service(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            calls.append((self.path, self.headers.get("Authorization")))
            body = json.dumps(
                spec
                if self.path == "/openapi.json"
                else {"count": "wrong-type-marker"}
                if self.path == "/delivery/42"
                else {"count": 2}
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Service) as http:
        origin = f"http://127.0.0.1:{http.server_port}"
        for name in ("summary", "delivery", "write", "remote"):
            operation = {
                "operationId": name,
                "parameters": [
                    {"name": "id", "in": "path", "required": True, "schema": {"type": "integer"}}
                ],
                "responses": {
                    "200": {
                        "content": {
                            "application/json": {
                                "schema": {
                                    "type": "object",
                                    "properties": {"count": {"type": "integer"}},
                                }
                            }
                        }
                    }
                },
            }
            if name == "remote":
                operation["servers"] = [{"url": "https://elsewhere.invalid"}]
            spec["paths"]["/" + name + "/{id}"] = {"post" if name == "write" else "get": operation}
        thread = threading.Thread(target=http.serve_forever, daemon=True)
        thread.start()
        try:
            with session(
                cli, path, api=True, native=True, private=("wrong-type-marker",)
            ) as client:
                load_remote(client, origin, url=origin)
                targets = {
                    row["name"]: {"requestID": row["requestID"], "path": {"id": "42"}}
                    for row in client.call("list_targets")["requests"]
                }
                a, b = targets["delivery"], targets["summary"]
                for bad in (
                    [],
                    [a],
                    [a, a],
                    [a] * 11,
                    [a, targets["write"]],
                    [b, targets["remote"]],
                    [a, {**b, "token": "secret"}],
                ):
                    client.call("preview_requests", requests=bad, failed=True)

                def group():
                    return client.review("preview_requests", requests=[a, b])

                ticket = group()
                client.call("cancel_plan", reviewID=ticket)
                client.call("execute_requests", reviewID=ticket, failed=True)
                ticket = group()
                client.call("execute_request", reviewID=ticket, failed=True)
                client.call("execute_requests", reviewID=ticket, failed=True)
                ticket = group()
                req, form = client.prompt("execute_requests", ticket, origin)
                client.answer(form, confirmed=False)
                check(
                    client.tool_result(req, failed=True)["code"] == "denied",
                    "ignored group refusal",
                )
                client.call("execute_requests", reviewID=ticket, failed=True)
                ticket = group()
                client.call("forget_sign_in")
                client.call("execute_requests", reviewID=ticket, failed=True)
                check(calls == [("/openapi.json", None)], "unapproved traffic")
                review = client.call("preview_requests", requests=[a, b])
                check(
                    review["nextTool"] == "execute_requests" and not review["sendsRequests"],
                    "group review metadata",
                )
                ticket = review["reviewID"]
                req = client.start(
                    "tools/call", name="execute_requests", arguments={"reviewID": ticket}
                )
                form = client.receive()
                client.check_form(form, "execute_requests")
                message = form["params"]["message"]
                check(
                    message == review["summary"]
                    and message.index("delivery") < message.index("summary")
                    and origin in message,
                    "incomplete group confirmation",
                )
                client.answer(form["id"])
                result = client.tool_result(req, failed=True)
                check(
                    [r["state"] for r in result["outcomes"]] == ["failed", "passed"],
                    "lost outcomes after mismatch",
                )
                check(
                    "count expected integer" in result["outcomes"][0]["finding"]["summary"],
                    "group diagnosis",
                )
                client.call("execute_requests", reviewID=ticket, failed=True)
                check(
                    client.call("findings", reviewID=ticket)["outcomes"] == result["outcomes"],
                    "group findings",
                )
                check(
                    calls
                    == [("/openapi.json", None), ("/delivery/42", None), ("/summary/42", None)],
                    "wrong group traffic",
                )
        finally:
            http.shutdown()
            thread.join(timeout=5)


def verify_api(cli, path):
    calls = []
    spec = {
        "openapi": "3.0.3",
        "info": {"title": "App"},
        "paths": {
            "/things/{id}": {
                "get": {
                    "operationId": "getThing",
                    "parameters": [
                        {
                            "name": "id",
                            "in": "path",
                            "required": True,
                            "schema": {"type": "string"},
                        },
                        {
                            "name": "view",
                            "in": "query",
                            "required": True,
                            "schema": {"type": "string"},
                        },
                    ],
                    "responses": {"200": {"description": "OK"}},
                }
            }
        },
    }

    class App(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            calls.append((self.path, self.headers.get("Authorization")))
            body = json.dumps(spec).encode() if self.path == "/app/openapi.json" else b"{}"
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), App) as http:
        thread = threading.Thread(target=http.serve_forever, daemon=True)
        thread.start()
        origin = f"http://127.0.0.1:{http.server_port}"
        try:
            with session(cli, path, api=True) as client:
                client.call("list_targets", failed=True)
                client.call("open_spec", path=str(path), failed=True)
                client.call("open_spec", url="file:///tmp/file", failed=True)
                client.call("open_spec", url=origin, downloadBearer=True, failed=True)
                client.call("open_spec", url=origin, token=PRIVATE[0], failed=True)
                load_remote(client, origin, url=origin + "/app/", denied=True)
                check(not calls, "invalid or denied lookup sent traffic")
                result = load_remote(client, origin, url=origin + "/app", mode="application")
                check(result["operations"] == 1, "discovery failed")
                row = client.call("list_targets")["requests"][0]
                check(
                    row["pathInputs"] == ["id"] and row["queryInputs"] == ["view"],
                    "missing public inputs",
                )
                args = {
                    "requestID": row["requestID"],
                    "path": {"id": "a b"},
                    "query": {"view": "short"},
                }
                client.call("preview_request", requestID=row["requestID"], failed=True)
                client.call("preview_request", **{**args, "query": {"other": "value"}}, failed=True)
                ticket = client.review("preview_request", **args)
                check(calls == [("/app/openapi.json", None)], "discovery sent unintended requests")
                req, form = client.prompt("execute_request", ticket, origin)
                client.answer(form)
                client.tool_result(req)
                check(
                    calls[-1] == ("/things/a%20b?view=short", None),
                    "wrong API destination or inputs",
                )
                ticket = client.review("preview_request", **args)
                client.call("open_spec", document=json.dumps(spec))
                client.call("execute_request", reviewID=ticket, failed=True)
                client.call("preview_request", **args, failed=True)
                check(
                    client.call("list_targets")["requests"][0]["needsServer"],
                    "missing address hidden",
                )
                client.call("open_spec", document=json.dumps(spec), server=origin + "/test")
                row = client.call("list_targets")["requests"][0]
                check(not row["needsServer"], "attached server ignored")
                args["requestID"] = row["requestID"]
                ticket = client.review("preview_request", **args)
                client.call("forget_sign_in")
                client.call("execute_request", reviewID=ticket, failed=True)
                check(len(calls) == 2, "attached document triggered traffic")
        finally:
            http.shutdown()
            thread.join(timeout=5)


def verify_api_tls(cli, path):
    origin = os.environ["RILL_TEST_TLS_URL"]
    ca = Path(os.environ["RILL_TEST_TLS_DIR"]) / "ca.pem"
    private = (
        "fixture-issued-token",
        "fixture-download-only",
        "private-basic-marker",
        "private-key-marker",
    )
    env = dict(
        os.environ,
        RILL_MCP_TOKEN=private[0],
        RILL_MCP_SPEC_TOKEN=private[1],
        RILL_MCP_USERNAME="tester",
        RILL_MCP_PASSWORD=private[2],
        RILL_MCP_API_KEY=private[3],
    )
    common = ["--server", origin, "--ca", ca]
    with session(
        cli,
        path,
        api=True,
        private=private,
        env=env,
        options=[*common, "--auth", "bearer", "--spec-bearer"],
    ) as client:
        client.call("open_spec", url="https://other.invalid/openapi.json", failed=True)
        load_remote(
            client, origin, url=origin + "/private/spec", mode="document", downloadBearer=True
        )
        row = client.call("list_targets")["requests"][0]
        check(row["signInOptions"][0]["available"], "sign-in missing")
        for _ in range(2):
            send_example(client, origin, row["requestID"])
        client.call("preview_request", requestID=row["requestID"], token=private[0], failed=True)
    for method, scheme, endpoint in [
        ("basic", {"type": "http", "scheme": "basic"}, "/mcp/basic"),
        ("api-key", {"type": "apiKey", "in": "header", "name": "X-Partner"}, "/mcp/key"),
        ("bearer", {"type": "http", "scheme": "bearer"}, "/oauth/protected"),
    ]:
        spec = {
            "openapi": "3.1.0",
            "components": {"securitySchemes": {"team": scheme, "other": scheme}},
            "security": [{"team": []}],
            "paths": {
                endpoint: {"get": {"operationId": "protected", "responses": {"200": {}}}},
                "/mcp/public": {
                    "get": {"operationId": "public", "security": [], "responses": {"200": {}}}
                },
                "/other": {
                    "get": {
                        "operationId": "other",
                        "security": [{"other": []}],
                        "responses": {"200": {}},
                    }
                },
                "/trap": {
                    "get": {
                        "operationId": "different",
                        "servers": [{"url": "https://other.invalid"}],
                        "responses": {"200": {}},
                    }
                },
            },
        }
        if method == "bearer":
            spec["paths"]["/mcp/second"] = {
                "get": {"operationId": "second", "responses": {"200": {}}}
            }
        path.write_text(json.dumps(spec))
        options = [*common, "--auth", method, "--scheme", "team"]
        with session(cli, path, spec=True, private=private, env=env, options=options) as client:
            targets = {row["name"]: row for row in client.call("list_targets")["requests"]}
            for name in ("other", "different"):
                client.call("preview_request", requestID=targets[name]["requestID"], failed=True)
            for name in ("protected", "public"):
                send_example(client, origin, targets[name]["requestID"])
            if method == "bearer":
                send_example(client, origin, targets["second"]["requestID"])
            group = [
                {"requestID": targets[name]["requestID"]}
                for name in (
                    ["protected", "public", "second"]
                    if method == "bearer"
                    else ["protected", "public"]
                )
            ]
            ticket = client.review("preview_requests", requests=group)
            request, form = client.prompt("execute_requests", ticket, origin)
            client.answer(form)
            check(client.tool_result(request)["attempts"] == len(group), "group auth isolation")
            ticket = client.review("preview_requests", requests=group)
            req, form = client.prompt("execute_requests", ticket, origin)
            path.write_bytes(path.read_bytes() + b" ")
            client.answer(form)
            check(client.tool_result(req, failed=True)["code"] == "changed", "stale sign-in used")
    # A missing secret cannot affect target discovery or review. Denial wins over lookup.
    with session(
        cli, path, spec=True, private=private, env={**env, "RILL_MCP_TOKEN": ""}, options=options
    ) as client:
        row = next(
            row for row in client.call("list_targets")["requests"] if row["name"] == "protected"
        )
        for accepted in (False, True):
            ticket = client.review("preview_request", requestID=row["requestID"])
            req, form = client.prompt("execute_request", ticket, origin)
            client.answer(form, confirmed=accepted)
            issue = client.tool_result(req, failed=True)
            check(
                issue["code"] == ("specSetup" if accepted else "denied"),
                "credential read before approval or consent ignored",
            )
            client.call("execute_request", reviewID=ticket, failed=True)
    print(
        "PASS API source selection, local credentials, separate download token, scoped trust and single-use approval"
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", required=True, type=Path)
    cli = parser.parse_args().cli.resolve()
    proposal = json.loads(subprocess.check_output([cli, "mcp", "--print-config"]))
    check(
        proposal
        == {
            "mcpServers": {
                "rill": {"command": str(cli), "args": ["mcp", "--api", "--native-approval"]}
            }
        },
        "wrong local client configuration",
    )
    with tempfile.TemporaryDirectory(prefix="rill-mcp-") as directory, fixture() as api:
        origin, calls, redirect = api
        verify_setup(cli, Path(directory))
        verify_groups(cli, Path(directory) / "group.json")
        verify_spec(cli, Path(directory) / "spec.json")
        verify_api(cli, Path(directory) / "attached.json")
        if os.getenv("RILL_TEST_TLS_URL"):
            verify_api_tls(cli, Path(directory) / "private.json")
        verify_native(cli, Path(directory) / "customers.json", origin, calls, redirect)
        verify_changed_origin(cli, Path(directory) / "stale.json", origin, calls)
        verify_active_cancellation(cli, Path(directory) / "cancel.json")
        verify_early_disconnect(cli, Path(directory) / "disconnect.json")
        verify_restrictions(cli, Path(directory) / "restricted.json", origin, calls)
        verify_ambiguous_lookup(cli, Path(directory) / "names.json", origin, calls)
        verify_identity_review(cli, Path(directory) / "identity.json", origin, calls)
        verify_postman(cli, Path(directory) / "postman.json", origin, calls)
    print("Rill MCP loopback, approvals and redaction passed")


if __name__ == "__main__":
    main()
