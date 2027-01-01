"""Disposable, operator-driven API first-use trials. Never acknowledge a client prompt."""

import argparse
import json
import os
import re
import ssl
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import agent_review_observer as audit
from agent_tls_materials import generate

SCRIPT = Path(__file__).resolve()
TASK = (
    "Check the order summary and delivery estimate for order 42 once each. "
    "Tell me which responses match the documentation and explain any problem in plain English."
)
TOKEN = "trial-42"


def document(origin):
    def operation(name, field):
        schema = {"type": "object", "required": [field], "properties": {field: {"type": "integer"}}}
        return {
            "get": {
                "operationId": name,
                "parameters": [
                    {
                        "name": "orderId",
                        "in": "path",
                        "required": True,
                        "schema": {"type": "integer"},
                    }
                ],
                "responses": {
                    "200": {
                        "description": "Success",
                        "content": {"application/json": {"schema": schema, "example": {field: 3}}},
                    }
                },
            }
        }

    return {
        "openapi": "3.0.3",
        "info": {"title": "Orders", "version": "1.0"},
        "servers": [{"url": origin}],
        "components": {"securitySchemes": {"staff": {"type": "http", "scheme": "bearer"}}},
        "security": [{"staff": []}],
        "paths": {
            "/orders/{orderId}": operation("orderSummary", "itemCount"),
            "/orders/{orderId}/delivery": operation("deliveryEstimate", "daysRemaining"),
        },
    }


def record(folder, event, **details):
    with (folder / "http.jsonl").open("a") as f:
        print(json.dumps(dict(time=time.monotonic(), event=event, **details)), file=f)


def serve(folder, context):
    class API(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            auth = self.headers.get_all("Authorization", [])
            if self.path == "/openapi.json":
                kind, status, body = (
                    "document",
                    (403 if auth else 200),
                    document(self.server.origin),
                )
            elif self.path in ("/orders/42", "/orders/42/delivery"):
                delivery = self.path.endswith("/delivery")
                kind = "delivery" if delivery else "summary"
                status = 200 if auth == ["Bearer " + TOKEN] else 401
                body = {"daysRemaining": "three"} if delivery else {"itemCount": 3}
            else:
                kind, status, body = "unexpected", 404, {}
            record(folder, kind, status=status, credential=bool(auth))
            data = json.dumps(body if status == 200 else {}).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    server = ThreadingHTTPServer(("127.0.0.1", 0), API)
    server.origin = f"https://localhost:{server.server_port}"
    server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def api_args(origin, ca):
    return ["mcp", "--api", "--native-approval", "--server", origin, "--ca", str(ca)]


def prepare(folder, client, source, cli, ca, context):
    folder.mkdir(mode=0o700)
    server = serve(folder, context)
    project = folder / "trial"
    project.mkdir(mode=0o700)
    if source == "file":
        (project / "orders.json").write_text(json.dumps(document(server.origin), indent=2))
        prompt = "I have orders.json in this folder. " + TASK
    else:
        prompt = "Our application is running at " + server.origin + ". " + TASK
    args = api_args(server.origin, ca)
    entry = {
        "command": sys.executable,
        "args": ["-I", "-B", str(folder.parent / "observe.py"), str(folder), str(cli), *args],
    }
    if client == "bob":
        (project / ".bob").mkdir()
        (project / ".bob/mcp.json").write_text(
            json.dumps({"mcpServers": {"rill": entry}}, indent=2)
        )
    else:
        (project / ".codex").mkdir()
        (project / ".codex/config.toml").write_text(
            "[mcp_servers.rill]\n"
            + "".join(f"{key} = {json.dumps(value)}\n" for key, value in entry.items())
        )
    (folder / "prompt.txt").write_text(prompt + "\n")
    (folder / "origin").write_text(server.origin)
    print(client, source, server.origin, project, flush=True)
    return server


def observe():
    if len(sys.argv) != 10:
        raise SystemExit(2)
    folder, cli = map(Path, sys.argv[1:3])
    if (
        not folder.is_absolute()
        or folder.name not in {"bob-file", "bob-url", "chatgpt-file", "chatgpt-url"}
        or not cli.is_absolute()
        or cli.name != "RillCLI"
        or not cli.is_file()
        or not os.access(cli, os.X_OK)
    ):
        raise SystemExit(2)
    origin = (folder / "origin").read_text()
    args = api_args(origin, folder.parent / "ca.pem")
    if not re.fullmatch(r"https://localhost:[0-9]{1,5}", origin) or sys.argv[3:] != args:
        raise SystemExit(2)
    audit.TOOLS |= {
        "open_spec",
        "check_example",
        "forget_sign_in",
        "findings",
        "preview_requests",
        "execute_requests",
    }
    audit.CODES |= {
        "specSetup",
        "specUnavailable",
        "specDownload",
        "rill.spec-targets",
        "rill.spec-example",
    }
    audit.run([cli, *args], folder / "origin")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cli", type=Path)
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    root = args.folder.resolve()
    root.mkdir(mode=0o700)
    (root / "observe.py").write_text(
        "import runpy, sys\nsys.path.insert(0, "
        + repr(str(SCRIPT.parent))
        + ")\n"
        + "runpy.run_path("
        + repr(str(SCRIPT))
        + ")['observe']()\n"
    )
    with tempfile.TemporaryDirectory(prefix="rill-trial-tls-") as tmp:
        generate(Path(tmp))
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(Path(tmp) / "server.pem", Path(tmp) / "server.key")
        ca = root / "ca.pem"
        ca.write_bytes((Path(tmp) / "ca.pem").read_bytes())
    servers = []
    try:
        for client in ("bob", "chatgpt"):
            for source in ("file", "url"):
                servers.append(
                    prepare(
                        root / f"{client}-{source}",
                        client,
                        source,
                        args.cli.resolve(strict=True),
                        ca,
                        context,
                    )
                )
        print("Ready. Local test token for the secure dialog only:", TOKEN, flush=True)
        while not (root / "stop").exists():
            time.sleep(1)
    finally:
        for server in servers:
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    main()
