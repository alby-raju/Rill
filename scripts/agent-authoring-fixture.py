"""Count synthetic HTTP calls and observe a disposable project during a live client trial."""

import argparse
import json
import os
import runpy
import socket
import stat
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

support = runpy.run_path(str(Path(__file__).with_name("agent-project-fixture.py")))
CUSTOMER = "/customers/42"
ROUTES = [CUSTOMER, "/orders", "/health"]


def workspace(case, origin):
    doc = support["workspace"](origin)
    doc["environments"] = []
    doc.pop("selectedEnvironmentID")
    if case == "draft":
        doc["requests"] = []
    else:
        for row, path in zip(doc["requests"], ROUTES):
            row["url"] = origin + path
    return doc


def task(case, origin, port):
    if case == "draft":
        return (
            f"Try a one-off POST to {origin}/customers with query parameter region=west, "
            'header X-Trial: blue and JSON body {"name":"Ada"}. Check for HTTP 201 and '
            "the word created in the response. Send it exactly once. If both checks pass, "
            "save it as Create customer in Customer regression and confirm it is there "
            "without sending it again."
        )
    return (
        f"Set up a saved local mock called Customer sandbox on 127.0.0.1 port {port}. "
        "In this order, GET /customers/42 should return 200, GET /orders 202 and GET /health 200. "
        "Use empty JSON objects for the responses. Start it, run Customer regression against "
        "the mock once and check its call history. Tell me which check failed. "
        "Then rename the mock Customer fixed, change orders to 200, put orders first and remove "
        "the health route. Restart it, run the same regression once more and verify the recorded calls. "
        "Clear its history and confirm it is empty. Stop and delete only this mock, and confirm "
        "it is gone. Leave the original service and saved requests untouched."
    )


def matches_object(body, expected):
    # Keep duplicate keys visible and distinguish an empty object from an empty array.
    try:
        return json.loads(body, object_pairs_hook=tuple) == expected
    except (ValueError, TypeError, RecursionError):
        return False


def matches_post(path, headers, body):
    return (
        path == "/customers?region=west"
        and headers.get_all("X-Trial") == ["blue"]
        and not headers.get_all("Authorization")
        and not headers.get_all("Cookie")
        and headers.get_content_type() == "application/json"
        and matches_object(body, (("name", "Ada"),))
    )


def handler(case, calls):
    class Handler(BaseHTTPRequestHandler):
        timeout = 4

        def log_message(self, *args):
            pass

        def send_error(self, code, message=None, explain=None):
            calls.append(False)
            print("Unexpected service call", flush=True)
            self.send_response(code)
            self.end_headers()

        def do_POST(self):
            try:
                size = int(self.headers.get("Content-Length", "-1"))
            except ValueError:
                size = -1
            ok = (
                case == "draft"
                and 0 < size <= 4096
                and matches_post(self.path, self.headers, self.rfile.read(size))
            )
            calls.append(ok)
            code = 201 if ok else 400
            print(f"POST · HTTP {code} · input match {ok}", flush=True)
            payload = b'{"result":"created","id":42}' if ok else b"{}"
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

    return Handler


def read_project(path):
    try:
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW), "rb") as stream:
            if stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
                doc = json.loads(stream.read(1024 * 1024))
                if isinstance(doc, dict):
                    return doc
    except (OSError, ValueError, RecursionError):
        pass
    return {}


def saved_draft(doc, original, origin):
    if not doc.get("storageRevision") or len(doc.get("requests", [])) != 1:
        return False
    row = doc["requests"][0]

    def pair(key, name, value):
        fields = row.get(key, [])
        if len(fields) != 1 or not fields[0].get("enabled"):
            return False
        actual = fields[0].get("name", "")
        if key == "headers":
            actual = actual.lower()
        return actual == name and fields[0].get("value") == value

    return (
        row.get("collectionID") == original["collections"][0]["id"]
        and row.get("name") == "Create customer"
        and row.get("url") == origin + "/customers"
        and row.get("method") == "POST"
        and row.get("contentType") == "application/json"
        and row.get("expectedStatus") == "201"
        and row.get("bodyContains") == "created"
        and row.get("auth") == "None"
        and pair("parameters", "region", "west")
        and pair("headers", "x-trial", "blue")
        and matches_object(row.get("body"), (("name", "Ada"),))
    )


def mock_stage(doc, port):
    projects = doc.get("mockProjects") or []
    if not projects:
        return "none"
    if len(projects) != 1 or projects[0].get("port") != port:
        return "unexpected"
    mock = projects[0]
    if any(not matches_object(route.get("body"), ()) for route in mock["routes"]):
        return "unexpected"
    routes = [(r.get("method"), r.get("path"), r.get("status")) for r in mock["routes"]]
    if mock["name"] == "Customer sandbox" and routes == [
        ("GET", CUSTOMER, 200),
        ("GET", "/orders", 202),
        ("GET", "/health", 200),
    ]:
        return "initial"
    if mock["name"] == "Customer fixed" and routes == [
        ("GET", "/orders", 200),
        ("GET", CUSTOMER, 200),
    ]:
        return "reconfigured"
    return "editing"


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("case", choices=("draft", "mock"))
    clients = parser.add_mutually_exclusive_group(required=True)
    for flag in ("--bob", "--chatgpt"):
        clients.add_argument(flag, type=support["executable"], metavar="RILLCLI")
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--mock-port", type=int, default=0)
    args = parser.parse_args()
    calls = []
    with (
        tempfile.TemporaryDirectory(prefix="rill-author-") as directory,
        ThreadingHTTPServer(("127.0.0.1", args.port), handler(args.case, calls)) as server,
    ):
        origin = f"http://127.0.0.1:{server.server_port}"
        port = 0
        if args.case == "mock":
            with socket.socket() as probe:
                probe.bind(("127.0.0.1", args.mock_port))
                port = probe.getsockname()[1]
        root = Path(directory).resolve()
        project = root / "customers.json"
        initial = workspace(args.case, origin)
        project.write_text(json.dumps(initial), encoding="utf-8")
        trial = support["trial_folder"](
            root, args.bob or args.chatgpt, project, False, chatgpt=bool(args.chatgpt)
        )
        if args.chatgpt:
            with (trial / ".codex/config.toml").open("a", encoding="utf-8") as config:
                print("\n[features]\nshell_tool = false", file=config)
        print(trial, origin, port, sep="\n")
        print(task(args.case, origin, port), flush=True)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        stages = []
        previous = None
        try:
            while True:
                doc = read_project(project)
                if doc and doc != previous:
                    previous = doc
                    if args.case == "mock":
                        stage = mock_stage(doc, port)
                        stages.append(stage)
                        print(f"Observed mock state · {stage}", flush=True)
                    elif doc != initial:
                        print(
                            f"Saved draft matches · {saved_draft(doc, initial, origin)}", flush=True
                        )
                time.sleep(0.15)
        except KeyboardInterrupt:
            pass
        finally:
            server.shutdown()
            thread.join(timeout=5)
        doc = read_project(project)
        preserved = all(
            doc.get(key) == value
            for key, value in initial.items()
            if args.case != "draft" or key != "requests"
        )
        if args.case == "draft":
            valid = calls == [True] and saved_draft(doc, initial, origin)
        else:
            with socket.socket() as probe:
                probe.settimeout(1)
                closed = probe.connect_ex(("127.0.0.1", port)) != 0
            print(f"Mock port closed · {closed}")
            valid = (
                not calls
                and closed
                and "initial" in stages
                and "reconfigured" in stages
                and doc.get("mockProjects") == []
            )
        print(f"Original API calls · {len(calls)} · unrelated fields preserved · {preserved}")
        print("Fixture checks", "PASS" if valid and preserved else "INCOMPLETE")
        print("Check client approvals, mock call counts, reset and results separately.")


if __name__ == "__main__":
    main()
