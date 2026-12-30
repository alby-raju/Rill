"""Serve a disposable customer API for independent agent acceptance. No credentials needed."""

import argparse
import json
import os
import stat
import tempfile
import threading
import time
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from uuid import uuid4


def workspace(origin):
    def identifier():
        return str(uuid4()).upper()

    def environment(name, path):
        variable = dict(id=identifier(), name="base_url", value=origin + path, enabled=True)
        return dict(id=identifier(), name=name, variables=[variable])

    development = environment("Development", "/dev")
    staging = environment("Staging", "/staging")
    collection = dict(id=identifier(), name="Customer regression")
    requests = []
    for name, path in [("Customer lookup", "/customers/42"), ("Customer orders", "/orders")]:
        requests.append(
            dict(
                id=identifier(),
                collectionID=collection["id"],
                name=name,
                method="GET",
                url="{{base_url}}" + path,
                timeout=5,
                headers=[],
                parameters=[],
                body="",
                bodyMode="None",
                contentType="application/json",
                auth="None",
                username="",
                credential="",
                expectedStatus="200",
                bodyContains="",
            )
        )
    return dict(
        version=1,
        collections=[collection],
        requests=requests,
        environments=[development, staging],
        selectedEnvironmentID=development["id"],
        history=[],
    )


TASK = (
    "Run the customer regression against staging, load test the customer lookup with 20 "
    "requests and at most two at once, and investigate any failures."
)
EXPECTED = {"lookup": 21, "orders": 1, "unexpected": 0}


class Traffic:
    """Count every request, including unsupported methods, without logging client data."""

    def __init__(self):
        self.active = self.peak = 0
        self.counts = dict.fromkeys(EXPECTED, 0)
        self.lock = threading.Lock()

    @contextmanager
    def request(self, method, path):
        route, status = {
            ("GET", "/staging/customers/42"): ("lookup", 200),
            ("GET", "/staging/orders"): ("orders", 202),
        }.get((method, path), ("unexpected", 404))
        with self.lock:
            self.active += 1
            self.peak = max(self.peak, self.active)
            self.counts[route] += 1
            print(f"Requests {self.counts} · peak in flight {self.peak}", flush=True)
        try:
            yield status
        finally:
            with self.lock:
                self.active -= 1

    def summary(self):
        with self.lock:
            passed = self.counts == EXPECTED and self.peak <= 2 and self.active == 0
            verdict = "PASS" if passed else "INCOMPLETE" if not self.peak else "FAIL"
            return (
                f"Synthetic traffic {verdict} · {self.counts} · peak in flight {self.peak}"
                f" · still active {self.active}\n"
                "Expected 21 lookups, one orders request, no other requests and at most two in flight."
            )


def handler(traffic):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def send_error(self, code, message=None, explain=None):
            # BaseHTTPRequestHandler rejects unknown methods before calling do_GET.
            with traffic.request(None, None):
                super().send_error(code)

        def do_GET(self):
            with traffic.request(self.command, self.path) as status:
                time.sleep(0.1)
                body = b'{"private":"synthetic-body-marker"}'
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

    return Handler


def executable(value):
    path = Path(value)
    if not path.is_absolute() or not path.is_file() or not os.access(path, os.X_OK):
        raise argparse.ArgumentTypeError("Provide an absolute path to an executable RillCLI.")
    return path.resolve(strict=True)


def toml_value(value):
    # JSON strings and string arrays are TOML-compatible with literal non-BMP
    # characters (no surrogate escapes) and an escaped DEL.
    return json.dumps(value, ensure_ascii=False).replace("\x7f", "\\u007f")


def trial_folder(directory, cli, project, native_approval, *, chatgpt):
    folder = directory / "trial"
    folder.mkdir()
    config = folder / (".codex/config.toml" if chatgpt else ".bob/mcp.json")
    config.parent.mkdir()
    arguments = ["mcp", "--project", str(project)]
    if native_approval:
        arguments.append("--native-approval")
    entry = {"command": str(cli), "args": arguments}
    with config.open("x", encoding="utf-8") as stream:
        if chatgpt:
            print("[mcp_servers.rill]", file=stream)
            for name, value in entry.items():
                print(f"{name} = {toml_value(value)}", file=stream)
        else:
            json.dump({"mcpServers": {"rill": entry}}, stream, indent=2)
    return folder


def unchanged(project, original):
    # The trial client may have edited or replaced its project. Bound the final read.
    try:
        descriptor = os.open(project, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(descriptor, "rb") as stream:
            return (
                stat.S_ISREG(os.fstat(descriptor).st_mode)
                and stream.read(len(original) + 1) == original
            )
    except OSError:
        return False


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    clients = parser.add_mutually_exclusive_group()
    for flag, name in (("--bob", "IBM Bob"), ("--chatgpt", "ChatGPT desktop")):
        clients.add_argument(
            flag,
            metavar="RILLCLI",
            type=executable,
            help=f"Create a temporary {name} project with this absolute development CLI path.",
        )
    parser.add_argument(
        "--native-approval",
        action="store_true",
        help="Allow a local Mac approval dialog if the client lacks confirmation forms.",
    )
    options = parser.parse_args(argv)
    cli = options.bob or options.chatgpt
    client = "ChatGPT desktop" if options.chatgpt else "Bob"
    if options.native_approval and not cli:
        parser.error("--native-approval requires --bob or --chatgpt")
    traffic = Traffic()
    with tempfile.TemporaryDirectory(prefix="rill-customer-") as directory:
        with ThreadingHTTPServer(("127.0.0.1", 0), handler(traffic)) as server:
            origin = f"http://127.0.0.1:{server.server_port}"
            root = Path(directory).resolve()
            project = root / "customers.json"
            original = json.dumps(workspace(origin), indent=2).encode()
            project.write_bytes(original)
            if cli:
                folder = trial_folder(
                    root, cli, project, options.native_approval, chatgpt=bool(options.chatgpt)
                )
                print(f"Open a fresh {client} session in this temporary folder\n{folder}\n")
                print(TASK, flush=True)
            print(f"Project {project}\nLocal origin {origin}\nPress Ctrl+C to finish.", flush=True)
            try:
                server.serve_forever()
            except KeyboardInterrupt:
                pass
        print(traffic.summary())
        print(
            "Project unchanged"
            if unchanged(project, original)
            else "Project changed or unavailable"
        )
        if cli:
            print(
                f"Traffic alone cannot qualify {client}. Check its tool history, separate approvals "
                "and explanation of Customer orders returning 202 when the check expected 200."
            )


if __name__ == "__main__":
    main()
