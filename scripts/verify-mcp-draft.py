"""Verify temporary HTTP drafts, separate persistence consent and stale review handling."""

import argparse
import json
import runpy
import tempfile
import threading
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from uuid import UUID, uuid4

SCRIPTS = Path(__file__).resolve().parent
mcp = runpy.run_path(str(SCRIPTS / "verify-mcp.py"))
project_fixture = runpy.run_path(str(SCRIPTS / "agent-project-fixture.py"))
check = mcp["check"]
BODY = '{"customer":{"name":"temporary-body-marker"}}'
PRIVATE = ("temporary-body-marker",)


@contextmanager
def service():
    calls = []

    class Handler(BaseHTTPRequestHandler):
        timeout = 5

        def log_message(self, *args):
            pass

        def send_error(self, code, message=None, explain=None):
            calls.append(False)
            self.send_response(code)
            self.end_headers()

        def do_GET(self):
            self.send_response(500)
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"id")

        def do_POST(self):
            correct = (
                self.path == "/customers?region=private-query-marker"
                and self.headers.get_all("X-Trial") == ["private-header-marker"]
                and not self.headers.get_all("Authorization")
                and not self.headers.get_all("Cookie")
                and self.headers.get_content_type() == "application/json"
                and self.headers.get("Content-Length") == str(len(BODY))
                and self.rfile.read(len(BODY)) == BODY.encode()
            )
            calls.append(correct)
            response = b'{"id":42,"details":"synthetic-body-marker"}'
            self.send_response(201 if correct else 400)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}", calls
        finally:
            server.shutdown()
            thread.join(timeout=5)


def draft(origin):
    return dict(
        name="Create customer",
        method="POST",
        url=origin + "/customers",
        query=[dict(name="region", value="private-query-marker")],
        headers=[dict(name="X-Trial", value="private-header-marker")],
        body=BODY,
        contentType="application/json",
        expectedStatus=201,
        bodyContains="id",
    )


def preview(client, inputs, *, failed=False):
    request = client.start("tools/call", name="preview_draft", arguments=inputs)
    result = client.tool_result(request, failed=failed)
    if failed:
        check(result["code"] in {"input", "unsupported"}, "missing safe validation error")
        return
    check(result["sendsRequests"] is False and result["nextTool"] == "execute_request", "preview")
    UUID(result["draftID"])
    UUID(result["reviewID"])
    check(result["draftID"] != result["reviewID"], "execution and save have different authority")
    return result


def execute(client, origin, calls, path):
    original = path.read_bytes()
    before = len(calls)
    staged = preview(client, draft(origin))
    check(
        all(
            part in staged["summary"]
            for part in ("One attempt", "Expect HTTP 201", "Check response text")
        ),
        "draft review omitted the execution limit or checks",
    )
    request, prompt = client.prompt("execute_request", staged["reviewID"], origin)
    check(len(calls) == before and path.read_bytes() == original, "draft had early effects")
    client.answer(prompt)
    result = client.tool_result(request)
    check(result["passed"] and result["outcomes"][0]["finding"]["status"] == 201, "wrong verdict")
    client.call("execute_request", reviewID=staged["reviewID"], failed=True)
    check(calls[before:] == [True] and path.read_bytes() == original, "run saved or replayed")
    return staged["draftID"]


def save_prompt(client, draft_id, *, label="Unfiled", **options):
    args = dict(draftID=draft_id, **options)
    request = client.start("tools/call", name="save_draft", arguments=args)
    prompt = client.receive()
    client.check_form(prompt, "save_draft")
    message = prompt["params"]["message"]
    check(
        "Create customer" in message
        and options.get("collectionID", "Unfiled") in message
        and label in message
        and "Expect HTTP 201" in message
        and "Check response text" in message,
        "save review omitted the request or destination",
    )
    return request, prompt["id"]


def verify(cli, path, origin, calls):
    project = project_fixture["workspace"](origin)
    project["requests"] = []
    collection = project["collections"][0]["id"]
    original = json.dumps(project).encode()
    path.write_bytes(original)
    inputs = draft(origin)
    with mcp["session"](cli, path, private=PRIVATE) as client:
        tools = {item["name"] for item in client.rpc("tools/list")["result"]["tools"]}
        check({"preview_draft", "save_draft", "execute_request"} <= tools, "draft discovery")
        for invalid in (
            {"url": origin + "/customers/:id"},
            {"url": origin + "/customers?token=private-query-marker"},
            {"headers": [dict(name="Authorization", value="private-header-marker")]},
            {"headers": [dict(name="Host", value="localhost")]},
            {"query": [dict(name="api_key", value="private-query-marker")]},
            {"body": "{"},
            {"body": '{"nested":{"signature":"temporary-body-marker"}}'},
            {
                "body": "%61uth=temporary-body-marker",
                "contentType": "application/x-www-form-urlencoded",
            },
            {"body": "%ZZ=bad", "contentType": "application/x-www-form-urlencoded"},
            {"body": '{"password":"temporary-body-marker"}'},
            {"body": '{"name":"{{customer}}"}'},
            {"expectedStatus": 700},
            {"approved": True},
        ):
            preview(client, {**inputs, **invalid}, failed=True)
        client.call("save_draft", draftID=str(uuid4()), failed=True)
        declined = preview(client, inputs)
        request, prompt = client.prompt("execute_request", declined["reviewID"], origin)
        client.answer(prompt, action="decline")
        check(client.tool_result(request, failed=True)["code"] == "denied", "decline ignored")
        client.call("save_draft", draftID=declined["draftID"], failed=True)
        check(not calls and path.read_bytes() == original, "invalid or declined draft had effects")

        declined_id = execute(client, origin, calls, path)
        request, prompt = save_prompt(client, declined_id)
        client.answer(prompt, action="decline")
        check(client.tool_result(request, failed=True)["code"] == "denied", "save refusal lost")
        check(path.read_bytes() == original and len(calls) == 1, "declined save persisted")

        stale = preview(client, inputs)
        draft_id = execute(client, origin, calls, path)
        request, prompt = save_prompt(
            client, draft_id, collectionID=collection, label="Customer regression"
        )
        check(path.read_bytes() == original, "premature persistence")
        client.answer(prompt)
        saved = client.tool_result(request)["savedRequestID"]
        client.call("execute_request", reviewID=stale["reviewID"], failed=True)
        client.call("save_draft", draftID=draft_id, failed=True)
        targets = client.call("list_targets")["requests"]
        check([row["id"] for row in targets] == [saved], "stale discovery after save")
        updated = json.loads(path.read_bytes())
        check(updated.get("storageRevision") and len(updated["requests"]) == 1, "bad revision")
        row = updated["requests"][0]
        check(row["id"] == saved and row["collectionID"] == collection, "wrong saved request")
        for key in ("name", "url", "method", "body", "bodyContains", "contentType"):
            check(row[key] == inputs[key], f"lost {key}")
        for key, source in (("parameters", "query"), ("headers", "headers")):
            check(inputs[source][0].items() <= row[key][0].items(), f"lost {source}")
        check(row["expectedStatus"] == "201" and row["auth"] == "None", "lost checks or auth")
        check(len(calls) == 2, "save sent traffic")

    # An edit made while a confirmation is visible must win over either operation.
    before = path.read_bytes()
    changed = before + b"\n"
    with mcp["session"](cli, path, private=PRIVATE) as client:
        ticket = preview(client, inputs)["reviewID"]
        request, prompt = client.prompt("execute_request", ticket, origin)
        path.write_bytes(changed)
        client.answer(prompt)
        check(client.tool_result(request, failed=True)["code"] == "changed", "stale dispatch")
        check(len(calls) == 2, "changed workspace sent draft")
    unsafe = str(uuid4()).upper()
    changed_project = json.loads(changed)
    changed_project["collections"].append(dict(id=unsafe, name="private-query-marker\nUnfiled"))
    path.write_text(json.dumps(changed_project), encoding="utf-8")
    with mcp["session"](cli, path, private=PRIVATE) as client:
        draft_id = execute(client, origin, calls, path)
        # A multiline collection name must not alter the approval message or hide the ID.
        request, prompt = save_prompt(client, draft_id, collectionID=unsafe, label=unsafe)
        path.write_bytes(before)
        client.answer(prompt)
        check(client.tool_result(request, failed=True)["code"] == "changed", "stale write")
        check(path.read_bytes() == before and len(calls) == 3, "stale save changed the project")
    with mcp["session"](cli, path, private=PRIVATE) as client:
        for explicit in (False, True):
            data = dict(
                name="Status check", method="GET", url=origin + "/status", bodyContains="id"
            )
            if explicit:
                data["expectedStatus"] = 500
            ticket = preview(client, data)["reviewID"]
            request, prompt = client.prompt("execute_request", ticket, origin)
            client.answer(prompt)
            result = client.tool_result(request, failed=not explicit)
            check(result["passed"] is explicit, "a content-only match hid an unexpected 500")


def verify_missing_project_at_save(cli, path, origin, calls):
    original = path.read_bytes()
    with mcp["session"](cli, path, private=PRIVATE) as client:
        sibling = execute(client, origin, calls, path)
        draft_id = execute(client, origin, calls, path)
        pending = preview(client, draft(origin))["reviewID"]
        before = len(calls)
        request, prompt = save_prompt(client, draft_id)
        path.unlink()
        client.answer(prompt)
        result = client.tool_result(request, failed=True)
        check(result["code"] == "changed", "missing project did not invalidate this session")
        check(not path.exists(), "saving recreated the missing project")

        # Restoring the exact bytes must not revive either kind of pending review.
        path.write_bytes(original)
        blocked = client.call("execute_request", reviewID=pending, failed=True)
        check(blocked["code"] == "expired", "restoring the project revived an execution review")
        blocked = client.call("save_draft", draftID=sibling, failed=True)
        check(blocked["code"] == "expired", "restoring the project revived a draft")
        check(path.read_bytes() == original and len(calls) == before, "stale review had effects")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=project_fixture["executable"], required=True)
    cli = parser.parse_args().cli
    with tempfile.TemporaryDirectory(prefix="rill-mcp-draft-") as folder, service() as api:
        path = Path(folder) / "customers.json"
        verify(cli, path, *api)
        verify_missing_project_at_save(cli, path, *api)
    print("Rill MCP draft validation, execution, explicit save and stale review checks passed")


if __name__ == "__main__":
    main()
