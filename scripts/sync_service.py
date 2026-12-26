"""Single-host account service and browser client. Use a trusted reverse proxy for TLS."""

import argparse
import base64
import hashlib
import hmac
import http.client
import json
import os
import re
import secrets
import sqlite3
import subprocess
import threading
from contextlib import closing
from pathlib import Path
from socketserver import TCPServer, ThreadingMixIn
from urllib.parse import urlsplit
from wsgiref.simple_server import WSGIRequestHandler, WSGIServer, make_server

LIMIT = 32 * 1024 * 1024 + 33
WEB = Path(__file__).resolve().parent.parent / "web"
ASSETS = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/app.css": ("app.css", "text/css"),
    "/app.js": ("app.js", "text/javascript"),
    "/model.js": ("model.js", "text/javascript"),
    "/sync.js": ("sync.js", "text/javascript"),
    "/search.js": ("search.js", "text/javascript"),
    "/sw.js": ("sw.js", "text/javascript"),
    "/icon.svg": ("icon.svg", "image/svg+xml"),
    "/manifest.webmanifest": ("manifest.webmanifest", "application/manifest+json"),
}
CSP = (
    "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; "
    "connect-src 'self' https: http:; worker-src 'self'; manifest-src 'self'; "
    "frame-src 'self' blob:; frame-ancestors 'none'; form-action 'none'; base-uri 'none'"
)


class WebServer(ThreadingMixIn, WSGIServer):
    daemon_threads = True
    slots = threading.BoundedSemaphore(64)

    def server_bind(self):
        # Only the numeric loopback address is served. HTTPServer would wait
        # for a reverse DNS lookup before WSGI could signal readiness.
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]
        self.setup_environ()

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()


class LocalHandler(WSGIRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(20)

    def log_message(self, *args):
        pass  # Never log request paths, bodies or credentials.


def permitted_origin(value):
    # Only deployment configuration determines the network peer. No credentials,
    # paths, wildcard hosts, ambient proxies, redirects or insecure TLS options.
    if not re.fullmatch(r"(https://[a-z0-9.-]+|http://127\.0\.0\.1)(:[0-9]{1,5})?", value):
        raise ValueError("Expected an exact HTTPS origin or an explicit loopback test origin")
    origin = urlsplit(value)
    if not origin.hostname or origin.port == 0 or (origin.scheme == "http" and not origin.port):
        raise ValueError("Invalid origin")
    return origin


def relay(data, allowed):
    spec = json.loads(data)
    origin = allowed.get(spec["origin"])
    if not origin:
        raise PermissionError
    path = spec["path"]
    method = spec["method"]
    if (
        not re.fullmatch(r"/[!-~]{0,16383}", path)
        or path.startswith("//")
        or "\\" in path
        or "#" in path
        or not re.fullmatch("[A-Z-]{1,64}", method)
        or method in {"CONNECT", "TRACE", "TRACK"}
    ):
        raise ValueError
    headers = {}
    for key, value in spec["headers"].items():
        if (
            not re.fullmatch("[a-z0-9_-]{1,128}", key)
            or not re.fullmatch(r"[\x20-\x7e]{0,8192}", value)
            or key
            in {
                "host",
                "content-length",
                "connection",
                "expect",
                "cookie",
                "te",
                "trailer",
                "upgrade",
                "transfer-encoding",
                "accept-encoding",
                "forwarded",
                "origin",
                "referer",
            }
            or key.startswith(("sec-", "x-forwarded-", "proxy-"))
        ):
            raise ValueError
        headers[key] = value
    if len(headers) > 100 or sum(map(len, headers.values())) > 65536:
        raise ValueError
    body = base64.b64decode(spec["body"], validate=True) if "body" in spec else None
    cls = http.client.HTTPSConnection if origin.scheme == "https" else http.client.HTTPConnection
    with closing(cls(origin.hostname, origin.port, timeout=15)) as connection:
        connection.request(method, path, body, headers)
        with connection.getresponse() as response:
            result = response.read(8 * 1024 * 1024 + 1)
            if len(result) > 8 * 1024 * 1024:
                raise ValueError
            fields = [(k, v) for k, v in response.getheaders() if k.lower() != "set-cookie"]
            return json.dumps(
                {
                    "status": response.status,
                    "code": response.reason,
                    "headers": fields,
                    "body": base64.b64encode(result).decode(),
                }
            ).encode()


def application(database, invite, *, minimum_build=0, tools=None, origins=()):
    allowed = {name: permitted_origin(name) for name in origins}
    changed = threading.Condition()
    workers = threading.BoundedSemaphore(4)
    if not 0 <= minimum_build <= 999999999:
        raise ValueError("Invalid minimum client build")
    if not re.fullmatch(r"[A-Za-z0-9_-]{24,256}", invite):
        raise ValueError("Set RILL_SYNC_INVITE to a random 24–256 character base64url token")
    with closing(sqlite3.connect(database)) as db:
        db.executescript("""
            CREATE TABLE IF NOT EXISTS accounts (account BLOB PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS spaces (
                account BLOB REFERENCES accounts ON DELETE CASCADE,
                space TEXT, tag TEXT, content BLOB, PRIMARY KEY(account, space));
            """)

    def serve(env, start):
        def reply(status, content=b"", tag=None, *, mime="application/octet-stream", extra=()):
            headers = [("Cache-Control", "no-store"), ("X-Content-Type-Options", "nosniff")]
            if tag:
                headers.append(("ETag", tag))
            if content:
                headers.append(("Content-Type", mime))
            headers.extend(extra)
            start(status, headers)
            return [content]

        path, method = env["PATH_INFO"], env["REQUEST_METHOD"]
        if env.get("QUERY_STRING") or env.get("HTTP_TRANSFER_ENCODING"):
            return reply("400 Bad Request")
        if path in ASSETS and method == "GET":
            name, mime = ASSETS[path]
            return reply(
                "200 OK",
                (WEB / name).read_bytes(),
                mime=mime,
                extra=[
                    ("Content-Security-Policy", CSP),
                    ("Referrer-Policy", "no-referrer"),
                    ("X-Frame-Options", "DENY"),
                    ("Cross-Origin-Resource-Policy", "same-origin"),
                ],
            )
        if path == "/v1/tools" and method == "POST":
            if not tools:
                return reply("503 Service Unavailable")
            # Only same-origin browser clients. No relay, arbitrary argv or shell.
            if (
                env.get("HTTP_SEC_FETCH_SITE") != "same-origin"
                or env.get("HTTP_X_RILL_TOOLS") != "1"
            ):
                return reply("403 Forbidden")
            size = env.get("CONTENT_LENGTH", "")
            if not re.fullmatch(r"\d{1,8}", size) or not 0 < int(size) <= 16 * 1024 * 1024:
                return reply("413 Payload Too Large")
            if not workers.acquire(blocking=False):
                return reply("503 Service Unavailable")
            try:
                request = env["wsgi.input"].read(int(size))
                result = subprocess.run(
                    [str(tools), "web-tools"],
                    input=request,
                    timeout=12,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    cwd="/",
                    env={"PATH": "/usr/bin:/bin", "HOME": "/var/empty", "LC_ALL": "en_US.UTF-8"},
                )
                if result.returncode != 0 or len(result.stdout) > LIMIT:
                    return reply("422 Unprocessable Entity")
                return reply("200 OK", result.stdout, mime="application/json")
            except (OSError, subprocess.TimeoutExpired):
                return reply("503 Service Unavailable")
            finally:
                workers.release()
        token = re.fullmatch(r"Bearer ([A-Za-z0-9_-]{24,256})", env.get("HTTP_AUTHORIZATION", ""))
        if not token:
            return reply("401 Unauthorized")
        token = token.group(1).encode("ascii")
        version = env.get("HTTP_X_RILL_BUILD", "0")
        if not re.fullmatch(r"[0-9]{1,9}", version) or int(version) < minimum_build:
            return reply(
                "426 Upgrade Required", extra=[("X-Rill-Minimum-Build", str(minimum_build))]
            )
        with closing(sqlite3.connect(database)) as db, db:
            db.execute("PRAGMA foreign_keys=ON")
            if path == "/v1/accounts" and method == "POST":
                if not hmac.compare_digest(token, invite.encode("ascii")):
                    return reply("403 Forbidden")
                key = secrets.token_urlsafe(32).encode("ascii")
                db.execute("INSERT INTO accounts VALUES (?)", (hashlib.sha256(key).digest(),))
                return reply("201 Created", key)
            account = hashlib.sha256(token).digest()
            if not db.execute("SELECT 1 FROM accounts WHERE account=?", (account,)).fetchone():
                return reply("401 Unauthorized")
            if path == "/v1/send" and method == "POST":
                if not allowed or env.get("HTTP_SEC_FETCH_SITE") != "same-origin":
                    return reply("403 Forbidden")
                length = env.get("CONTENT_LENGTH", "")
                if not re.fullmatch(r"\d{1,8}", length) or not 0 < int(length) <= 12 * 1024 * 1024:
                    return reply("413 Payload Too Large")
                if not workers.acquire(blocking=False):
                    return reply("503 Service Unavailable")
                try:
                    result = relay(env["wsgi.input"].read(int(length)), allowed)
                    return reply("200 OK", result, mime="application/json")
                except PermissionError:
                    return reply("403 Forbidden")
                except (ValueError, TypeError, KeyError, AttributeError, RecursionError):
                    return reply("400 Bad Request")
                except (http.client.HTTPException, OSError):
                    return reply("502 Bad Gateway")
                finally:
                    workers.release()
            if path == "/v1/account":
                if method == "DELETE":
                    db.execute("DELETE FROM accounts WHERE account=?", (account,))
                    db.commit()
                    with changed:
                        changed.notify_all()
                elif method != "GET":
                    return reply("405 Method Not Allowed")
                return reply("204 No Content")
            if path == "/v1/spaces" and method == "GET":
                names = [
                    row[0]
                    for row in db.execute(
                        "SELECT space FROM spaces WHERE account=? ORDER BY space LIMIT 1000",
                        (account,),
                    )
                ]
                return reply("200 OK", "\n".join(names).encode())
            events = re.fullmatch(r"/v1/events/([A-Za-z0-9_-]{1,64})", path)
            if events and method == "GET":

                def updated():
                    row = db.execute(
                        "SELECT tag FROM spaces WHERE account=? AND space=?",
                        (account, events.group(1)),
                    ).fetchone()
                    return not row or row[0] != env.get("HTTP_IF_NONE_MATCH")

                with changed:
                    ready = changed.wait_for(updated, timeout=12)
                return reply("204 No Content" if ready else "304 Not Modified")
            route = re.fullmatch(r"/v1/spaces/([A-Za-z0-9_-]{1,64})", path)
            if not route:
                return reply("404 Not Found")
            identity = (account, route.group(1))
            if method == "GET":
                row = db.execute(
                    "SELECT tag, content FROM spaces WHERE account=? AND space=?", identity
                ).fetchone()
                if not row:
                    return reply("204 No Content")
                if row[0] == env.get("HTTP_IF_NONE_MATCH"):
                    return reply("304 Not Modified", tag=row[0])
                return reply(
                    "200 OK",
                    row[1],
                    row[0],
                    extra=[] if row[1].startswith(b"RILL2") else [("X-Rill-Legacy", "1")],
                )
            if method != "PUT":
                return reply("405 Method Not Allowed")
            length = env.get("CONTENT_LENGTH", "")
            if not re.fullmatch(r"\d{1,8}", length) or not 0 < int(length) <= LIMIT:
                return reply("413 Payload Too Large")
            content = env["wsgi.input"].read(int(length))
            if len(content) != int(length):
                return reply("400 Bad Request")
            if len(content) <= 33 or not content.startswith(b"RILL2"):
                return reply("426 Upgrade Required")
            tag = '"' + secrets.token_hex(16) + '"'
            db.execute("BEGIN IMMEDIATE")
            row = db.execute(
                "SELECT tag FROM spaces WHERE account=? AND space=?", identity
            ).fetchone()
            if row:
                if env.get("HTTP_IF_MATCH") != row[0]:
                    return reply("412 Precondition Failed")
            elif env.get("HTTP_IF_NONE_MATCH") != "*":
                return reply("412 Precondition Failed")
            db.execute(
                "INSERT OR REPLACE INTO spaces VALUES (?, ?, ?, ?)", (*identity, tag, content)
            )
            db.commit()
            with changed:
                changed.notify_all()
            return reply("204 No Content", tag=tag)

    return serve


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", required=True, type=Path)
    parser.add_argument("--port", type=int, default=18765)
    parser.add_argument("--ready-file", type=Path)
    parser.add_argument("--minimum-build", type=int, default=0)
    parser.add_argument(
        "--tools", type=Path, help="Installed RillCLI for local offline conversions only"
    )
    parser.add_argument(
        "--allow-origin",
        action="append",
        default=[],
        help="Exact HTTPS origin approved for optional signed-in server sending",
    )
    args = parser.parse_args()
    if args.tools and not args.tools.is_file():
        parser.error("Provide the path to a trusted RillCLI executable")
    os.umask(0o077)
    app = application(
        args.database,
        os.environ.pop("RILL_SYNC_INVITE", ""),
        minimum_build=args.minimum_build,
        origins=args.allow_origin,
        tools=args.tools.resolve() if args.tools else None,
    )
    with make_server(
        "127.0.0.1", args.port, app, server_class=WebServer, handler_class=LocalHandler
    ) as server:
        endpoint = f"http://127.0.0.1:{server.server_port}"
        if args.ready_file:
            args.ready_file.write_text(endpoint)
        print(f"Listening on {endpoint}", flush=True)
        server.serve_forever()
