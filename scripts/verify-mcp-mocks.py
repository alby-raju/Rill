"""Exercise mock editing, consent, listener ownership and cleanup through real local MCP."""

import argparse
import json
import runpy
import socket
import tempfile
from http.client import HTTPConnection
from pathlib import Path
from urllib.parse import urlsplit
from uuid import uuid4

fixture = runpy.run_path(str(Path(__file__).with_name("verify-mcp.py")))
workspace = runpy.run_path(str(Path(__file__).with_name("agent-project-fixture.py")))["workspace"]
session = fixture["session"]
check = fixture["check"]

ROUTE = dict(
    method="GET",
    path="/customers/{id}",
    status=200,
    headers={"X-Fixture": "private-header-marker"},
    body="synthetic-body-marker",
    scenario=dict(name="Customer", requiredState="start", nextState="served"),
)
CREATE = dict(scope="temporary", name="Customer responses", routes=[ROUTE])


def call(client, tool, expected=None, *, failed=False, **inputs):
    request = client.start("tools/call", name=tool, arguments=inputs)
    if expected:
        prompt = client.receive()
        client.check_form(prompt, tool)
        check(expected in prompt["params"]["message"], f"unclear {tool} review")
        client.answer(prompt["id"])
    return client.tool_result(request, failed=failed)


def prompt_for(client, tool, **inputs):
    request = client.start("tools/call", name=tool, arguments=inputs)
    prompt = client.receive()
    client.check_form(prompt, tool)
    return request, prompt["id"]


def port_of(result):
    mock = result["mock"]
    url = urlsplit(mock["baseURL"])
    check(mock["state"] == "listening" and url.hostname == "127.0.0.1" and url.port, "loopback")
    return url.port


def get(port, status):
    connection = HTTPConnection("127.0.0.1", port, timeout=3)
    try:
        connection.request(
            "GET",
            "/customers/private-query-marker?tag=private-query-marker",
            headers={"X-Private": "private-header-marker"},
        )
        response = connection.getresponse()
        check(response.status == status, "wrong mock status")
        body = response.read()
        if status != 404:
            check(body == b"synthetic-body-marker", "wrong response body")
            check(response.getheader("X-Fixture") == "private-header-marker", "wrong header")
    finally:
        connection.close()


def check_closed(port):
    with socket.socket() as client:
        client.settimeout(2)
        check(client.connect_ex(("127.0.0.1", port)) != 0, "orphaned listener")


def temporary(cli, project):
    original = project.read_bytes()
    with session(cli, project) as client:
        names = {tool["name"] for tool in client.rpc("tools/list")["result"]["tools"]}
        check(
            {
                "list_mocks",
                "inspect_mock",
                "inspect_mock_calls",
                "create_mock",
                "update_mock",
                "configure_route",
                "delete_mock_route",
                "move_mock_route",
                "start_mock",
                "restart_mock",
                "reset_mock",
                "stop_mock",
                "delete_mock",
            }
            <= names,
            "mock discovery",
        )
        for bad in (
            {"host": "192.0.2.1"},
            {"host": "::"},
            {"port": True},
            {"approved": True},
            {"routes": [ROUTE, ROUTE]},
            {"routes": [dict(ROUTE, path="/a?x=1")]},
        ):
            call(client, "create_mock", failed=True, **{**CREATE, **bad})
        req, prompt = prompt_for(client, "create_mock", **CREATE)
        client.answer(prompt, action="decline")
        check(client.tool_result(req, failed=True)["code"] == "denied", "decline lost")
        check(client.call("list_mocks")["mocks"] == [], "declined change persisted")

        created = call(client, "create_mock", "In memory", **CREATE)["mock"]
        target = dict(mockID=created["mockID"])
        check(created["state"] == "stopped" and created["port"] == 0, "implicit listener")
        with session(cli, project) as other:
            check(other.call("list_mocks")["mocks"] == [], "session leak")
            other.call("start_mock", **target, failed=True)

        route = client.call("inspect_mock", **target, path=ROUTE["path"])["routes"][0]
        route_id = route["routeID"]
        with socket.socket() as blocker:
            blocker.bind(("127.0.0.1", 0))
            blocker.listen()
            call(client, "update_mock", "Update", **target, port=blocker.getsockname()[1])
            error = call(client, "start_mock", "127.0.0.1", **target, failed=True)
            check(error["code"] == "listenerUnavailable", "conflict lost")
        call(client, "update_mock", "Update", **target, port=0)
        port = port_of(call(client, "start_mock", "127.0.0.1", **target))
        client.call("start_mock", failed=True, **target)
        client.call("delete_mock", failed=True, **target)
        get(port, 200)
        get(port, 404)
        calls = client.call("inspect_mock_calls", **target)["calls"]
        check([row.get("routeID") for row in calls] == [route_id, None], "unsafe call evidence")
        check([row["status"] for row in calls] == [200, 404], "scenario state")
        reset = call(client, "reset_mock", "Reset scenarios", **target)
        check(reset["mock"]["requestCount"] == 0, "reset failed")
        changed = call(
            client,
            "configure_route",
            "Replace",
            **target,
            routeID=route_id,
            route=dict(ROUTE, status=202),
        )
        check(changed["mock"]["restartRequired"], "omitted pending changes")
        get(port, 200)
        replacement = port_of(call(client, "restart_mock", "Restart", **target))
        if replacement != port:
            check_closed(port)
        get(replacement, 202)
        call(client, "stop_mock", "Stop listening", **target)
        check_closed(replacement)
        call(client, "delete_mock_route", "Delete route", **target, routeID=route_id)
        check(client.call("inspect_mock", **target)["routes"] == [], "route still present")
        call(client, "configure_route", "Append", **target, route=ROUTE)
        check(client.call("inspect_mock", **target)["routes"][0]["status"] == 200, "append")
        specific = dict(ROUTE, path="/customers/private-query-marker", status=500)
        call(client, "configure_route", "Append", **target, route=specific)
        exact = client.call("inspect_mock", **target, path=specific["path"])["routes"][0]
        check(exact["position"] == 2, "wrong initial position")
        for invalid in [0, 3, True]:
            client.call(
                "move_mock_route", failed=True, **target, routeID=exact["routeID"], position=invalid
            )
        call(
            client, "move_mock_route", "Move route", **target, routeID=exact["routeID"], position=1
        )
        port = port_of(call(client, "start_mock", "127.0.0.1", **target))
        get(port, 500)
        prompt_for(client, "reset_mock", **target)
        # Closing the session with a pending approval must tear down the listener.
    check_closed(port)
    check(project.read_bytes() == original, "temporary project wrote disk")


def saved(cli, project):
    inputs = {**CREATE, "scope": "saved"}
    initial = json.loads(project.read_bytes())
    with session(cli, project, forms=False) as client:
        result = call(client, "create_mock", failed=True, **inputs)
        check(result["code"] == "unavailable", "missing form")
    with session(cli, project) as client:
        req, prompt = prompt_for(client, "create_mock", **inputs)
        client.send(method="notifications/cancelled", params={"requestId": req})
        client.answer(prompt)
        client.rpc("ping")
    check(json.loads(project.read_bytes()) == initial, "unconfirmed save")
    with session(cli, project) as client:
        old = client.review(
            "preview_request",
            requestID=initial["requests"][0]["id"],
            environmentID=initial["environments"][1]["id"],
        )
        created = call(client, "create_mock", "Writes the connected workspace", **inputs)["mock"]
        target = dict(mockID=created["mockID"])
        client.call("execute_request", reviewID=old, failed=True)
        check(client.call("list_mocks")["mocks"] == [created], "stale project after creating")
        saved = json.loads(project.read_bytes())
        check(saved["mockProjects"][0]["id"] == target["mockID"], "lost saved mock")
        for key, value in initial.items():
            check(saved[key] == value, "unrelated workspace fields modified")
        check(saved["storageRevision"], "missing revision")
        changed = call(
            client, "update_mock", "Writes the connected workspace", **target, name="Updated"
        )
        check(changed["mock"]["name"] == "Updated", "rename failed")
    with session(cli, project) as client:
        check(client.call("inspect_mock", **target)["mock"]["name"] == "Updated", "rename lost")
        before = project.read_bytes()
        request, prompt = prompt_for(client, "delete_mock", **target)
        client.answer(prompt, confirmed=False)
        client.tool_result(request, failed=True)
        check(project.read_bytes() == before, "refused delete persisted")
        request, prompt = prompt_for(client, "delete_mock", **target)
        project.write_bytes(before + b"\n")
        client.answer(prompt)
        error = client.tool_result(request, failed=True)
        check(error["code"] == "changed" and project.read_bytes() == before + b"\n", "stale delete")
    with session(cli, project) as client:
        request, prompt = prompt_for(client, "start_mock", **target)
        project.write_bytes(before)
        client.answer(prompt)
        check(client.tool_result(request, failed=True)["code"] == "changed", "stale start")
    with session(cli, project) as client:
        port = port_of(call(client, "start_mock", "127.0.0.1", **target))
        with session(cli, project) as other:
            check(
                other.call("inspect_mock", **target)["mock"]["state"] == "stopped",
                "listener shared across clients",
            )
            other.call("stop_mock", failed=True, **target)
        get(port, 200)
        project.write_bytes(before + b"\n")
        call(client, "stop_mock", "Stop listening", **target)
        check_closed(port)
        check(project.read_bytes() == before + b"\n", "stopping overwrote an outside edit")
    with session(cli, project) as client:
        deleted = call(client, "delete_mock", "cannot be undone", **target)
        check(deleted["deletedMockID"] == target["mockID"], "wrong delete")
        check(client.call("list_mocks")["mocks"] == [], "still present")
        check(json.loads(project.read_bytes())["mockProjects"] == [], "delete lost")


def overlapping_edits(cli, project):
    specific = dict(ROUTE, path="/customers/private-query-marker", status=202)
    health = dict(method="GET", path="/health", status=200, body="{}")
    with session(cli, project) as client:
        created = call(
            client,
            "create_mock",
            "Writes the connected workspace",
            name="Concurrent edits",
            scope="saved",
            routes=[ROUTE, specific, health],
        )
        target = dict(mockID=created["mock"]["mockID"])
        port = port_of(call(client, "start_mock", "Start", **target))
        get(port, 200)
        journal = client.call("inspect_mock_calls", **target)["calls"]
        check(len(journal) == 1, "missing initial mock call")
        routes = client.call("inspect_mock", **target)["routes"]
        first, second, third = [route["routeID"] for route in routes]
        before = project.read_bytes()

        # The second edit must return a tool result while the first review is still open.
        move, prompt = prompt_for(client, "move_mock_route", **target, routeID=second, position=1)
        busy = client.call("delete_mock_route", failed=True, **target, routeID=third)
        check(
            busy["kind"] == "rill.tool-error"
            and busy["code"] == "busy"
            and busy["recovery"] == "waitForTool",
            "overlap did not produce a recoverable tool error",
        )
        check(project.read_bytes() == before, "unapproved edit changed the project")
        client.answer(prompt)
        moved = client.tool_result(move)
        check(port_of(moved) == port and moved["mock"]["restartRequired"], "listener lost on move")
        updated = client.call("inspect_mock", **target)["routes"]
        check([r["routeID"] for r in updated] == [second, first, third], "busy edit replayed")
        check(len(json.loads(project.read_bytes())["mockProjects"][0]["routes"]) == 3, "lost route")

        call(client, "delete_mock_route", "Delete route", **target, routeID=third)
        pending = client.call("inspect_mock_calls", **target)
        check(port_of(pending) == port and pending["calls"] == journal, "edits reset call history")
        restarted = call(client, "restart_mock", "Restart", **target)
        replacement = port_of(restarted)
        if replacement != port:
            check_closed(port)
        check(restarted["mock"]["requestCount"] == 0, "restart retained old calls")
        check(restarted["mock"]["routeCount"] == 2, "reviewed delete did not take effect")
        get(replacement, 202)
        calls = client.call("inspect_mock_calls", **target)["calls"]
        check([r["routeID"] for r in calls] == [second], "unexpected calls after restart")
        call(client, "stop_mock", "Stop listening", **target)
        check_closed(replacement)
        call(client, "delete_mock", "cannot be undone", **target)


def run_against_mock(cli, project, original_origin):
    doc = workspace(original_origin)
    doc["environments"] = []
    doc.pop("selectedEnvironmentID")
    for req, path in zip(doc["requests"], ["/customers/42", "/orders"]):
        req["url"] = original_origin + path
    private = dict(
        doc["requests"][0],
        id=str(uuid4()).upper(),
        collectionID=None,
        name="Private",
        headers=[
            dict(
                id=str(uuid4()).upper(),
                enabled=True,
                name="Authorization",
                value="Bearer private-header-marker",
            )
        ],
    )
    doc["requests"].extend(
        [
            private,
            dict(
                private,
                id=str(uuid4()).upper(),
                headers=[],
                url=original_origin + "/orders?access_token=private-query-marker",
            ),
            dict(
                private,
                id=str(uuid4()).upper(),
                headers=[],
                method="POST",
                bodyMode="Raw text",
                body='{"account":{"password":"synthetic-body-marker"}}',
            ),
        ]
    )
    original = json.dumps(doc).encode()
    project.write_bytes(original)
    routes = [
        dict(method="GET", path="/customers/{id}", status=200, body="synthetic-body-marker"),
        dict(method="GET", path="/orders", status=202, body="synthetic-body-marker"),
    ]
    with session(cli, project) as client:
        created = call(client, "create_mock", "In memory", **{**CREATE, "routes": routes})["mock"]
        target = dict(mockID=created["mockID"])
        one = dict(requestID=doc["requests"][0]["id"], **target)
        suite = dict(collectionID=doc["collections"][0]["id"], **target)
        client.call("preview_request", failed=True, **one)
        live = call(client, "start_mock", "127.0.0.1", **target)
        port = port_of(live)
        url = live["mock"]["baseURL"]

        for guarded in doc["requests"][2:]:
            failure = client.call("preview_request", requestID=guarded["id"], failed=True, **target)
            check(failure["code"] == "unsupported", "private request was redirectable")
        # The same port does not guarantee the same scenario state or lease.
        stale = client.review("preview_request", **one)
        call(client, "reset_mock", "Reset scenarios", **target)
        client.call("execute_request", reviewID=stale, failed=True)
        check(client.call("inspect_mock_calls", **target)["calls"] == [], "reset plan dispatched")

        preview = client.call("preview_collection", **suite)
        check(url in preview["summary"], "review omitted actual listener URL")
        run, prompt = client.prompt("run_collection", preview["reviewID"], url)
        client.answer(prompt)
        report = client.tool_result(run, failed=True)
        check(
            [row["state"] for row in report["outcomes"]] == ["passed", "failed"], "mock regression"
        )
        check(report["outcomes"][1]["finding"]["status"] == 202, "mock mismatch missing")
        calls = client.call("inspect_mock_calls", **target)["calls"]
        check([row["status"] for row in calls] == [200, 202], "wrong route counts")

        draft = dict(method="GET", name="Mock", url=url + "/customers/7", **target)
        call(
            client, "preview_draft", failed=True, **{**draft, "url": "http://127.0.0.1:1/elsewhere"}
        )
        for approve in (False, True):
            review = call(client, "preview_draft", **draft)
            check("draftID" not in review, "temporary listener URL was eligible for saving")
            run, prompt = client.prompt("execute_request", review["reviewID"], url)
            client.answer(prompt, confirmed=approve)
            report = client.tool_result(run, failed=not approve)
            if approve:
                check(report["passed"], "approved draft failed")
            else:
                check(report["code"] == "denied", "draft refusal")
            check(
                len(client.call("inspect_mock_calls", **target)["calls"]) == 2 + int(approve),
                "wrong draft count",
            )
        stale = client.review("preview_request", **one)
        call(client, "stop_mock", "Stop listening", **target)
        client.call("execute_request", reviewID=stale, failed=True)
        check_closed(port)
    check(project.read_bytes() == original, "one-run mock override changed saved target")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    cli = parser.parse_args().cli.resolve()
    with tempfile.TemporaryDirectory(prefix="rill-mcp-mocks-") as root:
        project = Path(root) / "workspace.json"
        project.write_text(json.dumps(workspace("http://127.0.0.1:1")), encoding="utf-8")
        temporary(cli, project)
        saved(cli, project)
        overlapping_edits(cli, project)
        with fixture["fixture"]() as (origin, calls, _):
            run_against_mock(cli, project, origin)
            check(calls == [], "original service received traffic during a mock run")
    print("MCP mock lifecycle, redaction, revision checks and cleanup passed")


if __name__ == "__main__":
    main()
