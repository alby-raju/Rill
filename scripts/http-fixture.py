"""Loopback fixture for transport integration tests. No external service needed."""

import base64
import gzip
import hashlib
import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from socketserver import TCPServer
from urllib.parse import parse_qs


class LoopbackServer(ThreadingHTTPServer):
    def server_bind(self):
        # Avoid HTTPServer's reverse-DNS lookup on hosted runner networks.
        TCPServer.server_bind(self)
        self.server_name = "127.0.0.1"
        self.server_port = self.server_address[1]


class Handler(BaseHTTPRequestHandler):
    # Separate tokens prevent a previous request from satisfying a later test.
    pending = set()
    changed = threading.Condition()

    def held_response(self, token, action):
        if action in ("ready", "release"):
            with self.changed:
                ready = self.changed.wait_for(lambda: token in self.pending, timeout=5)
                if ready and action == "release":
                    self.pending.remove(token)
                    self.changed.notify_all()
            self.send_response(204 if ready else 503)
            self.end_headers()
            return

        if action == "resume":
            if (
                self.headers.get("Range") != "bytes=6-"
                or self.headers.get("If-Range") != '"fixture"'
            ):
                self.send_error(400)
                return
            self.send_response(206)
            self.send_header("ETag", '"fixture"')
            self.send_header("Content-Range", "bytes 6-11/12")
            self.send_header("Content-Length", "6")
            self.end_headers()
            tail = b"second"
        elif action == "chunks":
            self.protocol_version = "HTTP/1.1"
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            self.wfile.write(b"1\r\nx\r\n")
            self.wfile.flush()
            tail = b"1\r\ny\r\n0\r\n\r\n"
        elif action == "headers":
            tail = b""
        else:
            self.send_error(404)
            return

        # Only finish after the test observes a byte or cancels the request.
        # The deadline bounds failures and never turns buffering into a pass.
        with self.changed:
            self.pending.add(token)
            self.changed.notify_all()
            if not self.changed.wait_for(lambda: token not in self.pending, timeout=20):
                self.pending.discard(token)
                self.close_connection = True
                return
        try:
            if action == "headers":
                self.send_response(204)
                self.end_headers()
            else:
                self.wfile.write(tail)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_echo(self):
        length = int(self.headers.get("Content-Length", "0"))
        if length > 1024 * 1024:
            self.send_error(413)
            return
        payload = self.rfile.read(length)
        if self.path.startswith("/evidence/"):
            status, body = {
                ("POST", "/evidence/orders"): (202, b'{"id":"new"}'),
                ("POST", "/evidence/orders/accepted"): (201, b'{"id":"new"}'),
                ("GET", "/evidence/orders/old"): (404, b'{"internal":"PRIVATE_MARKER"}'),
                ("GET", "/evidence/orders/new"): (200, b'{"ok":true}'),
                ("GET", "/evidence/invoice"): (401, b'{"internal":"PRIVATE_MARKER"}'),
                ("POST", "/evidence/graphql"): (
                    200,
                    b'{"data":{"order":null},"errors":[{"message":"PRIVATE_MARKER"}]}',
                ),
            }.get((self.command, self.path), (400, b"{}"))
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/echo/login" and self.command == "POST":
            self.send_response(200)
            self.send_header(
                "Set-Cookie", "JSESSIONID=initial; Path=/echo; HttpOnly; SameSite=Strict"
            )
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path.startswith("/oauth/"):
            fields = parse_qs(payload.decode(), keep_blank_values=True)
            valid_client = (
                self.headers.get("Authorization")
                == "Basic " + base64.b64encode(b"fixture-client:fixture-secret").decode()
            )
            valid_client = valid_client or fields.get("client_secret") == ["fixture-secret"]
            valid_code = fields.get("code") == ["fixture-code"] and fields.get("client_id") == [
                "fixture-client"
            ]
            verifier = fields.get("code_verifier", [""])[0]
            challenge = (
                base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest())
                .decode()
                .rstrip("=")
            )
            valid_code = valid_code and challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
            valid = (fields.get("grant_type") == ["client_credentials"] and valid_client) or (
                fields.get("grant_type") == ["authorization_code"] and valid_code
            )
            status = 200 if valid else 400
            body = json.dumps(
                {"access_token": "fixture-access-token", "token_type": "Bearer", "expires_in": 3600}
                if valid
                else {"error": "invalid_client", "error_description": "SEEDED_SECRET"}
            ).encode()
            if self.path == "/oauth/redirect":
                status = 302
            if self.path == "/oauth/oversized":
                body = b"x" * 65537
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            if status == 302:
                self.send_header("Location", "/oauth/token")
            self.end_headers()
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if self.path.startswith("/redirect-"):
            self.send_response(307)
            self.send_header(
                "Location", "/echo" if self.path == "/redirect-same" else "http://127.0.0.1:9/echo"
            )
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        body = json.dumps(
            {
                "method": self.command,
                "path": self.path,
                "headers": dict(self.headers),
                **(
                    {"accept": self.headers.get_all("Accept", [])}
                    if self.path == "/echo/repeated"
                    else {}
                ),
                "body": base64.b64encode(payload).decode(),
            }
        ).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_POST = do_echo
    do_PUT = do_echo
    do_PATCH = do_echo
    do_DELETE = do_echo
    do_OPTIONS = do_echo

    def do_HEAD(self):
        lengths = self.headers.get_all("Content-Length", [])
        raw = lengths[0].strip(" \t") if lengths else "0"
        if len(lengths) > 1 or not raw.isascii() or not raw.isdecimal():
            self.send_error(400)
            return
        # Bound the decimal conversion as well as the body read.
        limit = 1024 * 1024
        digits = raw.lstrip("0") or "0"
        if len(digits) > len(str(limit)) or int(digits) > limit:
            self.send_error(413)
            return
        length = int(digits)
        data = self.rfile.read(length)
        if len(data) != length:
            self.send_error(400)
            return
        self.send_response(200)
        self.send_header("X-Received-Length", str(len(data)) if lengths else "absent")
        self.send_header("X-Received-Bytes", hashlib.sha256(data).hexdigest())
        self.send_header("Content-Length", "10000")
        self.end_headers()

    def do_GET(self):
        if self.path.startswith("/app/"):
            if self.path != "/app/v3/api-docs":
                self.send_error(404)
                return
            body = b'{"openapi":"3.1.0","paths":{"/json":{"get":{"responses":{"200":{}}}}}}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path.startswith(
            ("/chunked/", "/bytes/", "/unknown/", "/resume", "/echo/payload-other")
        ):
            self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.path in ("/payload-204", "/payload-205", "/payload-coding"):
            self.rfile.read(int(self.headers.get("Content-Length", "0")))
            self.send_response(200 if self.path.endswith("coding") else int(self.path[-3:]))
            if self.path.endswith("coding"):
                self.send_header("Content-Encoding", "gzip")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path == "/echo/payload-redirect":
            self.rfile.read(int(self.headers.get("Content-Length", "0")))
            self.send_response(307)
            self.send_header("Location", "/echo/result")
            self.send_header("Set-Cookie", "payload=yes; Path=/echo")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path == "/echo/payload-other":
            self.send_response(307)
            self.send_header("Location", "https://example.invalid/other")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path == "/echo/rotate":
            self.send_response(302)
            self.send_header(
                "Set-Cookie", "JSESSIONID=rotated; Path=/echo; HttpOnly; SameSite=Strict"
            )
            self.send_header("Location", "/echo/account")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path == "/echo/leave":
            self.send_response(302)
            self.send_header("Location", "/echo-other")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path.startswith("/run-connection/"):
            self.protocol_version = "HTTP/1.1"
            self.close_connection = self.headers.get("Connection", "").lower() == "close"
            if self.path.endswith("/cross-origin"):
                self.send_response(302)
                self.send_header("Location", "http://127.0.0.1:9/echo")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            body = json.dumps(
                {"peerPort": self.client_address[1], "cookie": self.headers.get("Cookie")}
            ).encode()
            self.send_response(200)
            self.send_header("Set-Cookie", "pooled=fixture; Path=/")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path in ("/cookie/set", "/cookie/expire", "/cookie/redirect"):
            self.send_response(302 if self.path == "/cookie/redirect" else 200)
            if self.path == "/cookie/set":
                self.send_header("Set-Cookie", "session=fixture; Path=/; HttpOnly")
                self.send_header("Set-Cookie", "scoped=fixture; Path=/echo/scoped")
                self.send_header("Set-Cookie", "foreign=fixture; Domain=example.invalid; Path=/")
            elif self.path == "/cookie/expire":
                self.send_header("Set-Cookie", "session=expired; Path=/; Max-Age=0")
            else:
                self.send_header("Set-Cookie", "redirect=fixture; Path=/")
                self.send_header("Location", "/echo")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path.startswith("/gzip/"):
            count = min(int(self.path.rsplit("/", 1)[1]), 1024 * 1024)
            body = gzip.compress(b"x" * count)
            self.send_response(200)
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path.startswith("/hold/") and self.path.count("/") == 3:
            _, _, token, action = self.path.split("/")
            return self.held_response(token, action)
        if self.path.startswith(("/echo", "/evidence/")):
            return self.do_echo()
        if self.path.startswith(("/bytes/", "/chunked/", "/unknown/")):
            mode, count = self.path.strip("/").split("/")
            count = min(int(count), 1024 * 1024)
            if mode == "chunked":
                self.protocol_version = "HTTP/1.1"
            self.send_response(200)
            if mode == "bytes":
                self.send_header("Content-Length", str(count))
            elif mode == "chunked":
                self.protocol_version = "HTTP/1.1"
                self.send_header("Transfer-Encoding", "chunked")
            else:
                self.send_header("Connection", "close")
                self.close_connection = True
            self.end_headers()
            try:
                while count:
                    chunk = b"x" * min(count, 512)
                    count -= len(chunk)
                    if mode == "chunked":
                        self.wfile.write(f"{len(chunk):x}\r\n".encode() + chunk + b"\r\n")
                    else:
                        self.wfile.write(chunk)
                if mode == "chunked":
                    self.wfile.write(b"0\r\n\r\n")
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if self.path == "/slow":
            time.sleep(5)
        if self.path in ("/download-truncated", "/download-over-limit", "/download-denied"):
            self.send_response(403 if self.path == "/download-denied" else 200)
            size = {
                "/download-truncated": 128 * 1024,
                "/download-over-limit": 256 * 1024 * 1024 + 1,
                "/download-denied": 0,
            }[self.path]
            self.send_header("Content-Length", str(size))
            self.end_headers()
            if self.path == "/download-truncated":
                self.wfile.write(b"x" * (70 * 1024))
            return
        if self.path in ("/resume", "/resume-restart", "/resume-invalid"):
            full = b"first-second"
            partial = self.path != "/resume-restart" and self.headers.get("Range") == "bytes=6-"
            body = full[6:] if partial else full
            self.send_response(206 if partial else 200)
            self.send_header("ETag", '"other"' if self.path == "/resume-invalid" else '"fixture"')
            if partial:
                self.send_header("Content-Range", "bytes 6-11/12")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if self.path == "/large":
            self.send_response(200)
            self.send_header("Content-Length", str(17 * 1024 * 1024))
            self.end_headers()
            try:
                for _ in range(17):
                    self.wfile.write(b"x" * (1024 * 1024))
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        xml = {
            "/xml-items": b'<items><item id="1">one &amp; two</item><item/></items>',
            "/xml-mixed": b"<p>Read <b>this</b> first.</p>",
            "/xml-invalid": b"<items><item></items>",
            "/xml-dtd": b"<!DOCTYPE items><items/>",
        }.get(self.path)
        if xml is not None:
            body = xml
        elif self.path == "/script-scalars":
            body = b'{"n":42,"text":"42","ok":true,"empty":null,"zero":-0}'
        else:
            body = b'{"message":"hello from fixture"}'
        self.send_response(200)
        self.send_header(
            "Content-Type", "application/xml" if xml is not None else "application/json"
        )
        self.send_header("X-Fixture", "Rill")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    import sys

    server = LoopbackServer(
        ("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 18749), Handler
    )
    print(f"Listening on http://127.0.0.1:{server.server_port}", flush=True)
    server.serve_forever()
