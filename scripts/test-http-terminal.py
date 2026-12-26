"""Exercise terminal options against disposable local services, never a user's CLI configuration."""

import argparse
import base64
import json
import os
import pty
import select
import signal
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class Receiver(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/must-not-send":
            self.server.unexpected.set()
        data = b""
        if self.headers.get("Transfer-Encoding") == "chunked":
            while True:
                length = int(self.rfile.readline(), 16)
                if length == 0:
                    self.rfile.readline()
                    break
                data += self.rfile.read(length)
                assert self.rfile.read(2) == b"\r\n"
        else:
            data = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.headers.get("Content-Encoding") == "deflate":
            data = zlib.decompress(data)
        message = {
            "method": self.command,
            "target": self.path,
            "values": self.headers.get_all("X-Tag", []),
            "data": base64.b64encode(data).decode(),
            "headers": dict(self.headers),
        }
        payload = json.dumps(message).encode()
        if self.path == "/digest" and not self.headers.get("Authorization", "").startswith(
            "Digest "
        ):
            self.send_response(401)
            self.send_header(
                "WWW-Authenticate",
                'Digest realm="fixture", nonce="nonce", qop="auth", algorithm=MD5',
            )
            payload = b""
        elif self.path == "/not-modified":
            self.send_response(304)
            payload = b""
        elif self.path == "/plain":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"OK")
            return
        elif self.path in ("/redirect", "/elsewhere", "/bounce", "/rotate"):
            self.send_response(302)
            if self.path == "/rotate":
                self.send_header("Set-Cookie", "s=rotated; Path=/")
            destination = {"/bounce": "/plain", "/elsewhere": self.server.other}
            self.send_header("Location", destination.get(self.path, "/result"))
            payload = b"redirecting"
        elif self.path == "/error":
            self.send_response(503)
        elif self.path == "/repeat":
            self.send_response(302)
            self.send_header("Location", "/repeat")
        elif self.path == "/events":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            self.wfile.write(b"data: one\n\ndata: two\n\n")
            return
        elif self.path == "/missing":
            self.send_response(404)
        elif self.path == "/continue" and self.headers["Range"] == "bytes=0-3":
            self.send_response(206)
            self.send_header("ETag", '"test"')
            self.send_header("Content-Range", "bytes 0-3/8")
            payload = b"init"
        elif self.path == "/continue":
            assert self.headers["Range"] == "bytes=4-"
            assert self.headers["If-Range"] == '"test"'
            self.send_response(206)
            self.send_header("ETag", '"test"')
            self.send_header("Content-Range", "bytes 4-7/8")
            payload = b"last"
        elif self.path == "/headers-only":
            self.send_response(200)
            self.send_header("Content-Length", "1")
            self.end_headers()
            time.sleep(3)
            return
        elif self.path == "/stream":
            self.send_response(200)
            self.end_headers()
            try:
                for _ in range(256):
                    self.wfile.write(b"x" * 65536)
            except (OSError, BrokenPipeError):
                pass
            return
        elif self.path == "/download":
            self.send_response(200)
            self.send_header("Content-Disposition", 'attachment; filename="answer.txt"')
            payload = b"text data"
        elif self.path == "/latin1":
            self.send_response(200)
            payload = b"caf\xe9"
        elif self.path == "/json-events":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            self.wfile.write(b'event: sample\ndata: {"n":1}\n\ndata: [DONE]\n\n')
            return
        elif self.path == "/utf16":
            self.send_response(200)
            self.send_header("Content-Type", "application/x-ndjson; charset=utf-16le")
            self.end_headers()
            self.wfile.write('{"n":"é"}\n{"n":2}\n'.encode("utf-16le"))
            return
        elif self.path == "/lines":
            self.send_response(200)
            payload = b'{"n":1}\n{"n":2}\n'
        else:
            self.send_response(200)
        if self.path == "/set":
            self.send_header("Set-Cookie", "s=one; Path=/")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if self.command == "HEAD":
            assert data == b"hello"
            self.server.head_payload = data
        else:
            self.wfile.write(payload)

    do_POST = do_GET
    do_HEAD = do_GET
    do_PROPFIND = do_GET


class SocksReceiver(Receiver):
    """Act as the SOCKS5 endpoint and terminate HTTP locally, never forward arbitrary traffic."""

    def handle(self):
        data = self.rfile
        assert data.read(1) == b"\x05"
        assert b"\x02" in data.read(data.read(1)[0])
        self.wfile.write(b"\x05\x02")
        assert data.read(1) == b"\x01"
        assert data.read(data.read(1)[0]) == b"demo"
        assert data.read(data.read(1)[0]) == b"example"
        self.wfile.write(b"\x01\x00")
        assert data.read(3) == b"\x05\x01\x00"
        kind = data.read(1)
        if kind == b"\x03":
            assert data.read(data.read(1)[0]) == b"example.invalid"
        else:
            assert kind == b"\x01" and data.read(4) == socket.inet_aton("127.0.0.1")
        assert data.read(2) == b"\x00\x50"
        self.wfile.write(b"\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x50")
        super().handle()


class EncryptedProxy(Receiver):
    def do_CONNECT(self):
        assert self.path == "localhost:18750"
        if self.headers.get("Proxy-Authorization") != "Basic ZGVtbzpleGFtcGxl":
            self.send_error(407)
            return
        with socket.create_connection(("127.0.0.1", 18750), timeout=3) as server:
            self.send_response(200, "Connection established")
            self.end_headers()
            self.server.connected = True
            try:
                while True:
                    ready = select.select([server, self.connection], [], [], 3)[0]
                    if not ready:
                        break
                    for src in ready:
                        chunk = src.recv(65536)
                        if not chunk:
                            return
                        (server if src is self.connection else self.connection).sendall(chunk)
            except OSError:
                pass


def interactive(binary, root, env, prompt, secret, *args):
    # Use a fresh controlling terminal so readpassphrase sees /dev/tty. The
    # launcher avoids running Python in preexec_fn in a multithreaded fixture.
    launcher = (
        "import os,sys,fcntl,termios; os.setsid(); "
        "fcntl.ioctl(0,termios.TIOCSCTTY,0); os.execv(sys.argv[1], sys.argv[1:])"
    )
    master, slave = pty.openpty()
    try:
        with subprocess.Popen(
            [sys.executable, "-c", launcher, binary, "http", *args],
            stdin=slave,
            stdout=slave,
            stderr=slave,
            cwd=root,
            env=env,
        ) as proc:
            try:
                transcript = b""
                sent = False
                deadline = time.monotonic() + 8
                while time.monotonic() < deadline:
                    if select.select([master], [], [], 0.1)[0]:
                        transcript += os.read(master, 4096)
                        if prompt in transcript and not sent:
                            os.write(master, secret + b"\n")
                            sent = True
                    elif proc.poll() is not None:
                        break
                assert sent and proc.poll() == 0, "terminal prompt failed"
                assert secret not in transcript, "secret echoed by terminal"
                return transcript
            finally:
                if proc.poll() is None:
                    proc.kill()
    finally:
        os.close(slave)
        os.close(master)


def check(binary, root, origin, tls):
    env = {
        "PATH": "/usr/bin:/bin",
        "HOME": str(root),
        "RILL_HTTP_CONFIG_DIR": str(root),
        "LC_ALL": "en_US.UTF-8",
    }

    def run(*args, body=b"", status=0, extra=None):
        result = subprocess.run(
            [binary, "http", *args],
            cwd=root,
            env={**env, **(extra or {})},
            capture_output=True,
            input=body,
            timeout=10,
        )
        assert result.returncode == status, (
            args,
            result.returncode,
            result.stderr[:512],
            result.stdout[:120],
        )
        if status == 0 and "-d" in args:
            assert b"Downloaded " in result.stderr and b"HTTP 200" in result.stderr
        return result.stdout

    def exchange(*args, **kwargs):
        return json.loads(run(*args, **kwargs))

    assert b"Styles" in run("--manual") and b"--format-options" in run("--help")
    assert run("--version").strip() and b"Rill" in run("--debug")
    assert b"Host: localhost:8080" in run("--offline", ":8080")
    assert b"GET /b//x%2Fy HTTP/" in run("--offline", "example.test/a/../b//x%2Fy")
    assert b"GET /a/../b HTTP/" in run("--path-as-is", "--offline", "example.test/a/../b")
    assert exchange(
        "--offline", "-p=B", origin, r"x\=y=\@literal", r"dir=C:\new", r"a\:b=hello\;world"
    ) == {"x=y": "@literal", "dir": r"C:\new", "a:b": "hello;world"}
    assert exchange(origin, r"a\=b==x\@y")["target"] == "/?a%3Db=x%40y"
    semi = root / "semi;colon.txt"
    semi.write_bytes(b"binary\x00\xff")
    assert run("--offline", "-pB", origin, r"@semi\;colon.txt") == semi.read_bytes()
    assert b"binary body" in run("--offline", "-pB", "--pretty=format", origin, r"@semi\;colon.txt")
    assert b'filename="f;name.txt"' in run(
        "--offline", "-pB", origin, r"name@semi\;colon.txt;filename=f\;name.txt"
    )
    assert run("--chunked", "-pB", origin, body=b"live\0bytes") == b"live\0bytes"
    source = root / "source.txt"
    source.write_text("hello")
    captured = exchange(
        "PROPFIND",
        origin + "/custom",
        "X-Tag:one",
        "x-tag:two",
        "tag==hello world",
        "tag==two",
        "X-File:@" + str(source),
    )
    assert captured["values"] == ["one", "two"] and captured["method"] == "PROPFIND"
    assert captured["target"] == "/custom?tag=hello+world&tag=two"
    assert captured["headers"]["X-File"] == "hello"
    assert exchange(origin, "q==@" + str(source))["target"] == "/?q=hello"
    assert run("--offline", "-pB", origin, "@" + str(source)) == b"hello"
    assert b"Content-Type: text/plain" in run("--offline", origin, "file@" + str(source))
    assert b"Content-Length: 0" in run("--offline", "--raw", "", "GET", origin)
    assert b"Content-Length" not in run("--offline", "GET", origin)
    assert exchange("--path-as-is", origin + "/a/../b")["target"] == "/a/../b"
    assert exchange(origin + "/a/../b")["target"] == "/b"
    assert exchange("--offline", "-pB", origin, "[2]=c", "[0]=a") == ["a", None, "c"]
    assert exchange("--offline", "-pB", origin, r"a\[b\]=@" + str(source), r"v[\3]:=true") == {
        "a[b]": "hello",
        "v": {"3": True},
    }
    assert b"X-Tag: one\nX-Tag: two" in run("--offline", origin, "X-Tag:one", "X-Tag:two")
    run("--offline", origin, "Authorization:one", "Authorization:two", status=2)
    run(origin, "Content-Length:3", status=2)
    run("--offline", origin, "Transfer-Encoding:chunked", status=2)
    run("--offline", origin, "Bad:ok\r\nInjected:value", status=2)
    assert exchange(origin, "X-Blank;")["headers"]["X-Blank"] == ""
    assert "User-Agent" not in exchange(origin, "User-Agent:")["headers"]
    assert b"User-Agent" not in run("--offline", origin, "User-Agent:")
    assert b"GET /" in run("-I", "--offline", origin, body=b"ignored")
    for options in ([], ["-xx"], ["--chunked"], ["--chunked", "-xx"]):
        message = exchange(*options, "GET", origin, body=b"binary\x00\xfe")
        assert base64.b64decode(message["data"]) == b"binary\x00\xfe"
    assert b"200" in run("-h", "--raw", "hello", "HEAD", origin)
    assert b"200" in run("-h", "--timeout", "1", origin + "/headers-only")
    with subprocess.Popen(
        [binary, "http", "-IS", origin + "/stream"],
        cwd=root,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    ) as proc:
        try:
            assert select.select([proc.stdout], [], [], 3)[0]
            proc.send_signal(signal.SIGINT)
            assert proc.wait(timeout=5) == 130
        finally:
            if proc.poll() is None:
                proc.kill()
    master, slave = pty.openpty()
    try:
        for _ in range(2):
            subprocess.run(
                [binary, "http", "-Id", origin + "/download"],
                cwd=root,
                env=env,
                stdout=slave,
                stderr=subprocess.PIPE,
                check=True,
                timeout=10,
            )
        assert (
            (root / "answer.txt").read_bytes()
            == (root / "answer.txt-1").read_bytes()
            == b"text data"
        )
    finally:
        os.close(master)
        os.close(slave)
    form = exchange(
        "--boundary",
        "fixed",
        "--multipart",
        origin,
        "a=1",
        "pic@" + str(source) + ";filename=p.txt;type=text/plain",
    )
    data = base64.b64decode(form["data"])
    assert (
        b"--fixed\r\n" in data
        and b'filename="p.txt"' in data
        and b"text/plain" in data
        and data.endswith(b"--fixed--\r\n")
    )
    assert exchange("-a", "user:password", origin)["headers"]["Authorization"].startswith("Basic ")
    assert exchange("-Abearer", "-a", "token", origin)["headers"]["Authorization"] == "Bearer token"
    assert exchange("-Adigest", "-a", "user:password", origin + "/digest")["headers"][
        "Authorization"
    ].startswith("Digest ")
    digest_post = exchange(
        "-Adigest", "-a", "user:password", "--raw", "challenge", origin + "/digest"
    )
    assert base64.b64decode(digest_post["data"]) == b"challenge"
    negotiated = run("-Adigest", "-a", "demo:password", "-v", origin + "/digest")
    assert b"Authorization: Digest" in negotiated and b"401" in negotiated and b"200" in negotiated
    netrc = root / "private-netrc"
    netrc.write_text("machine 127.0.0.1 login user password password\n")
    netrc.chmod(0o600)
    assert "Authorization" in exchange("--netrc-file", netrc, origin)["headers"]
    assert (
        "Authorization" not in exchange("--netrc-file", netrc, origin, "Authorization:")["headers"]
    )
    tty = interactive(binary, root, env, b"Password: ", b"password42", "-a", "demo", origin)
    assert base64.b64encode(b"demo:password42") in tty and b"HTTP/1.0 200" in tty
    with ThreadingHTTPServer(("127.0.0.1", 0), SocksReceiver) as proxy:
        threading.Thread(target=proxy.serve_forever, daemon=True).start()
        try:
            for scheme, host in [("socks5", "127.0.0.1"), ("socks5h", "example.invalid")]:
                address = f"{scheme}://demo:example@127.0.0.1:{proxy.server_port}"
                through = exchange("--proxy", address, f"http://{host}/proxied")
                assert through["target"] == "/proxied"
                assert "Proxy-Authorization" not in through["headers"]
        finally:
            proxy.shutdown()
    authproxy = origin.replace("http://", "http://demo:example@")
    assert b"Proxy-Authorization" not in run("-pH", "--proxy", authproxy, "http://example.invalid/")
    assert b"Authorization" not in run("-pH", "--netrc-file", netrc, origin)
    assert (
        exchange(origin, extra={"http_proxy": "http://127.0.0.1:1", "NO_PROXY": "127.0.0.1"})[
            "method"
        ]
        == "GET"
    )
    assert (
        exchange("--proxy", authproxy, "http://example.invalid/")["headers"]["Proxy-Authorization"]
        == "Basic ZGVtbzpleGFtcGxl"
    )
    assert (
        "Authorization" not in exchange("--ignore-netrc", "--netrc-file", netrc, origin)["headers"]
    )
    assert (
        exchange(
            "--proxy",
            "https:http://127.0.0.1:1",
            "--proxy",
            "http:" + origin,
            "http://example.invalid/path",
        )["target"]
        == "http://example.invalid/path"
    )
    assert (
        exchange("http://example.invalid/path", extra={"http_proxy": origin})["target"]
        == "http://example.invalid/path"
    )
    assert (
        exchange("--proxy", "http://127.0.0.1:1", "--proxy-bypass", "127.0.0.1", origin)["method"]
        == "GET"
    )
    history = run("-F", "--all", "-vv", origin + "/redirect")
    assert (
        b"302" in history
        and b"redirecting" in history
        and b"200" in history
        and b"Elapsed:" in history
    )
    assert "X-Secret" not in exchange("-F", origin + "/elsewhere", "X-Secret:private")["headers"]
    run("--check-status", origin + "/redirect", status=3)
    run("--check-status", origin + "/missing", status=4)
    run("--check-status", origin + "/error", status=5)
    run("-F", "--max-redirects=1", origin + "/repeat", status=6)
    assert run(origin + "/events") == b"data: one\n\ndata: two\n\n"
    assert exchange("-F", "--raw", "text", origin + "/redirect")["method"] == "GET"
    assert b"HTTP/1.0 302" in run("-F", "--all", "-P", "h", "-b", origin + "/redirect")
    assert b"HTTP/1.0 302" not in run("-F", "-P", "h", "-b", origin + "/redirect")
    assert b"\\u001B" in run(
        "--offline", "--pretty=colors", origin, "Content-Type:text/plain", "--raw", "\x1b"
    )
    assert b"\x1b[35m" in run("--offline", "--pretty=colors", "-s", "monokai", origin)
    assert b"\x1b[" not in run("--offline", "--pretty=colors", "-s", "bw", origin)
    for option, keys in (("--unsorted", ["z", "a"]), ("--sorted", ["a", "z"])):
        value = exchange("--offline", "-pB", "--pretty=format", option, origin, "z=1", "a=2")
        assert list(value) == keys
    assert list(
        exchange(
            "--offline",
            "-pB",
            "--pretty=format",
            "--format-options=json.sort_keys:false",
            "--sorted",
            origin,
            "z=1",
            "a=2",
        )
    ) == ["a", "z"]
    assert b"\x1b[" not in run(
        "--offline", "--pretty=colors", "--style=dracula", origin, extra={"NO_COLOR": "1"}
    )
    assert b"\x1b[96m" in run("--offline", "--pretty=colors", "--style=dracula", origin)
    events = run("--pretty=format", origin + "/json-events")
    assert b'event: sample\ndata: {\ndata:     "n": 1\ndata: }\n\ndata: [DONE]\n\n' == events, (
        events
    )
    unicode_lines = run("-S", "--pretty=format", origin + "/utf16")
    assert '    "n": "é"'.encode() in unicode_lines and b'    "n": 2' in unicode_lines
    assert b"    " not in run(
        "-S", "--pretty=format", "--response-mime=text/plain", origin + "/lines"
    )
    run("--max-headers=1", origin, status=1)
    run("--timeout=.1", origin + "/headers-only", status=2)
    run("http://127.0.0.1:1/", status=1)
    for level in ["-q", "-qq"]:
        failure = subprocess.run(
            [binary, "http", level, "--check-status", origin + "/missing"],
            input=b"",
            env=env,
            capture_output=True,
            timeout=8,
        )
        assert failure.returncode == 4 and failure.stdout == b""
        assert bool(failure.stderr) == (level == "-q")
    assert run("-q", origin) == b""
    assert run("--response-charset", "iso-8859-1", origin + "/latin1") == "café".encode()
    lines = run("-S", "--pretty", "format", "--format-options", "json.indent:4", origin + "/lines")
    assert b'    "n": 1' in lines and b'    "n": 2' in lines
    assert run("-d", origin + "/download") == b"text data"
    out = root / "file"
    run("-do", out, origin + "/download")
    assert out.read_bytes() == b"text data"
    out.write_bytes(b"init")
    run("-dco", out, "--resume-etag", '"test"', origin + "/continue")
    assert out.read_bytes() == b"initlast"
    out.write_bytes(b"init")
    run("-dco", out, origin + "/continue")
    assert out.read_bytes() == b"initlast"
    out.write_bytes(b"oops")
    run("-dco", out, origin + "/continue", status=1)
    assert out.read_bytes() == b"oops"
    assert b"GET" in run("--offline", "--session", "not-yet-created", origin)
    assert b"GET" in run("--offline", "--session-read-only", "not-yet-created", origin)
    assert not (root / "sessions").exists()
    run("--session", "sample", origin + "/set")
    session_file = next((root / "sessions").glob("*.rill"))
    before = session_file.read_bytes()
    assert b"s=one" not in before
    assert exchange("--session-read-only", "sample", origin)["headers"]["Cookie"] == "s=one"
    assert before == session_file.read_bytes()
    overridden = exchange("--session-read-only", "sample", origin, "Cookie:s=new; extra=test")
    assert set(overridden["headers"]["Cookie"].split("; ")) == {"s=new", "extra=test"}
    assert before == session_file.read_bytes()
    assert exchange("--session-read-only", "sample", origin)["headers"]["Cookie"] == "s=one"
    run("--session", "sample", origin, "Cookie:s=new; s=two", status=2)
    run("--session", "sample", origin, "Cookie:broken", status=2)
    run("--session", "sample", origin, "Cookie:__Secure-demo=bad", status=1)
    assert before == session_file.read_bytes()
    assert (
        exchange("-F", "--session-read-only", "sample", origin + "/rotate", "Cookie:s=old")[
            "headers"
        ]["Cookie"]
        == "s=rotated"
    )
    run("-F", "--session-read-only", "sample", origin + "/elsewhere", "Cookie:s=old", status=2)
    assert before == session_file.read_bytes()
    explicit = str(root / "readonly.rill")
    run("--session-read-only", explicit, origin + "/set", "Cookie:hello=world")
    snapshot = Path(explicit).read_bytes()
    assert b"world" not in snapshot
    reused = exchange("--session-read-only", explicit, origin)["headers"]["Cookie"]
    assert set(reused.split("; ")) == {"s=one", "hello=world"}
    assert Path(explicit).read_bytes() == snapshot
    run("--session", explicit, origin, "Cookie:hello=updated")
    updated = exchange("--session-read-only", explicit, origin)["headers"]["Cookie"]
    assert set(updated.split("; ")) == {"s=one", "hello=updated"}
    run("--session", explicit, origin.replace("127.0.0.1", "localhost"), "Cookie:x=one", status=1)
    copied = root / "copied.rill"
    copied.write_bytes(before)
    copied.chmod(0o600)
    for flag in ("--session", "--session-read-only"):
        assert b"Cookie: s=one" in run("--offline", flag, str(copied), origin)
        assert copied.read_bytes() == before and not (root / "copied.rill.lock").exists()
        assert b"Cookie:" not in run("--offline", flag, "sample", origin, "Cookie:")
    run("--offline", "--session", str(copied), "https://localhost/", status=1)
    config = root / "config.json"
    config.write_text(json.dumps({"default_options": ["--offline", "--pretty=none"]}))
    assert b"GET /" in run(origin)
    assert exchange("--no-offline", origin)["method"] == "GET"
    assert exchange("--no-config", origin)["method"] == "GET"
    config.write_text(
        json.dumps(
            {
                "default_options": [
                    "--proxy=http://127.0.0.1:1",
                    "--auth=demo:password",
                    "-vv",
                    "--pretty=all",
                    "--format-options=json.indent:9",
                ]
            }
        )
    )
    reset = exchange(
        "--no-proxy", "--no-auth", "--no-verbose", "--no-pretty", "--no-format-options", origin
    )
    assert "Authorization" not in reset["headers"]
    if tls:
        config.unlink()
        secure = "https://localhost:18750/"
        run(
            "--verify",
            tls / "ca.pem",
            "--ssl",
            "tls1.2",
            "--ciphers",
            "ECDHE-RSA-AES128-GCM-SHA256",
            secure,
        )
        run(
            "--verify",
            tls / "ca.pem",
            "--ssl",
            "tls1.2",
            "--ciphers",
            "not-a-cipher",
            secure,
            status=1,
        )
        run("--ignore-netrc", secure, status=1)
        encrypted_pair = root / "encrypted-combined.pem"
        encrypted_pair.write_bytes(
            (tls / "client.pem").read_bytes() + (tls / "client-encrypted.pem").read_bytes()
        )
        password = ["--cert-key-pass", " rill-fixture "]
        encrypted = ["--cert-key", tls / "client-encrypted.pem", *password]
        failures = []
        for cert, key, path, version in [
            (tls / "client.pem", encrypted, "client-rsa", []),
            (tls / "client.pem", ["--cert-key", tls / "client.key"], "client-rsa", []),
            (tls / "client.pem", encrypted, "client-rsa", ["--ssl", "tls1.2"]),
            (encrypted_pair, password, "client-rsa", []),
            (
                tls / "ec-client.pem",
                ["--cert-key", tls / "ec-client-encrypted.pem", *password],
                "client-ec",
                [],
            ),
        ]:
            try:
                headers = run(
                    "--debug",
                    "--print=h",
                    "--verify",
                    tls / "ca.pem",
                    "--cert",
                    cert,
                    *key,
                    *version,
                    "--check-status",
                    "https://localhost:18751/" + path,
                )
            except AssertionError as error:
                # Exercise every identity and protocol before failing the suite.
                _, code, stderr, _ = error.args[0]
                failures.append(
                    (
                        cert.name,
                        "encrypted" if "--cert-key-pass" in key else "plain",
                        version[-1] if version else "auto",
                        code,
                        stderr,
                    )
                )
            else:
                negotiated = "TLSv1.2" if version or not ssl.HAS_TLSv1_3 else "TLSv1.3"
                assert f"x-fixture-tls: {negotiated}".lower().encode() in headers.lower(), headers
        assert not failures, failures
        automatic = "TLSv1.3" if ssl.HAS_TLSv1_3 else "TLSv1.2"
        print(
            f"PASS terminal mTLS: RSA, encrypted RSA/EC, combined PEM, TLSv1.2 and auto ({automatic})"
        )
        run(
            "--verify",
            tls / "ca.pem",
            "--cert",
            encrypted_pair,
            "--cert-key-pass",
            "wrong",
            "--check-status",
            "https://localhost:18751/client-rsa",
            status=1,
        )
        for prompt in [[], ["--cert-key-pass", "-"]]:
            result = interactive(
                binary,
                root,
                env,
                b"Client key password: ",
                b" rill-fixture ",
                "--verify",
                tls / "ca.pem",
                "--cert",
                tls / "client.pem",
                "--cert-key",
                tls / "client-encrypted.pem",
                *prompt,
                "--check-status",
                "https://localhost:18751/client-rsa",
            )
            assert b"HTTP/1.0 200" in result
        session = ["--verify", tls / "ca.pem"]
        echo = secure + "session-echo"
        with ThreadingHTTPServer(("127.0.0.1", 0), EncryptedProxy) as proxy:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(tls / "server.pem", tls / "server.key")
            proxy.socket = context.wrap_socket(proxy.socket, server_side=True)
            proxy.connected = False
            threading.Thread(target=proxy.serve_forever, daemon=True).start()
            try:
                address = f"https://demo:example@localhost:{proxy.server_port}"
                proxy_args = [*session, "--proxy", address, "--proxy-ca-cert", tls / "ca.pem"]
                run(*session, "--proxy", address, echo, status=1)
                assert not proxy.connected
                run(
                    *session,
                    "--proxy",
                    address.replace("demo:example", "demo:wrong"),
                    "--proxy-ca-cert",
                    tls / "ca.pem",
                    echo,
                    status=1,
                )
                assert not proxy.connected
                result = exchange(*proxy_args, echo)
                assert proxy.connected and "Proxy-Authorization" not in result["headers"]
            finally:
                proxy.shutdown()
        with ThreadingHTTPServer(("127.0.0.1", 0), Receiver) as authentication:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(tls / "server.pem", tls / "server.key")
            authentication.socket = context.wrap_socket(authentication.socket, server_side=True)
            threading.Thread(target=authentication.serve_forever, daemon=True).start()
            try:
                challenge = f"https://localhost:{authentication.server_port}/digest"
                normal = challenge.removesuffix("digest")
                exchange(*session, "--session", "ordered", normal, "X-Tag:first", "x-tag:second")
                assert exchange(*session, "--session-read-only", "ordered", normal)["values"] == [
                    "first",
                    "second",
                ]
                assert exchange(
                    *session, "--session-read-only", "ordered", normal, "X-Tag:override"
                )["values"] == ["override"]
                exchange(*session, "--session", "digest", "-Adigest", "-a", "demo:pass", challenge)
                replay = exchange(*session, "--session-read-only", "digest", challenge)
                assert replay["headers"]["Authorization"].startswith("Digest ")
                assert b"pass" not in run("--offline", "--session", "digest", challenge)
            finally:
                authentication.shutdown()
        exchange(
            *session, "--session", "saved", echo, "X-Remember:present", "-Abearer", "-a", "secret"
        )
        saved = exchange(*session, "--session-read-only", "saved", echo)["headers"]
        saved = {key.lower(): value for key, value in saved.items()}
        assert saved["x-remember"] == "present" and saved["authorization"] == "Bearer secret"
        run(*session, "--session-read-only", "missing", echo, "X-First:original")
        run(*session, "--session-read-only", "missing", echo, "X-First:override")
        assert (
            b"x-first: original" in run("--offline", "--session-read-only", "missing", echo).lower()
        )
        run(*session, "--session-read-only", "saved", "-Abearer", echo, status=1)
        preview = run("--offline", "--session", "saved", echo).lower()
        assert b"x-remember: present" in preview and b"authorization: bearer secret" in preview
        suppress = run(
            "--offline", "--session", "saved", echo, "Authorization:", "X-Remember:other"
        ).lower()
        assert b"authorization:" not in suppress and b"x-remember: other" in suppress
        assert (
            run("--offline", "--session", "saved", echo).lower().splitlines()[0]
            == preview.splitlines()[0]
        )
        exchange(*session, "--session", "custom", echo, "User-Agent:client", "Accept:text/html")
        defaults = run("--offline", "--session", "custom", echo).lower()
        assert b"user-agent: client" in defaults and b"accept: text/html" in defaults
        run(
            "--verify",
            tls / "ca.pem",
            "--cert",
            tls / "client.pem",
            "--cert-key",
            tls / "client.key",
            "https://localhost:18751/",
        )
        combo = root / "client-combined.pem"
        combo.write_bytes((tls / "client.pem").read_bytes() + (tls / "client.key").read_bytes())
        run("--verify", tls / "ca.pem", "--cert", combo, "https://localhost:18751/")
    print("PASS terminal request, transport, output, proxy, authentication and session exercises")


def check_contract(command, root, origin, *, native):
    """Apply the same CLI behavior checks to Rill and the independent reference."""
    environment = {
        "PATH": "/usr/bin:/bin",
        "HOME": str(root),
        "RILL_HTTP_CONFIG_DIR": str(root / "native-contract"),
        "HTTPIE_CONFIG_DIR": str(root / "reference-contract"),
        "LC_ALL": "en_US.UTF-8",
    }

    def run(*args, extra=None, code=0, pretty="none"):
        result = subprocess.run(
            [*command, "-I", "--ignore-netrc", "--pretty=" + pretty, *args],
            env={**environment, **(extra or {})},
            cwd=root,
            input=b"",
            capture_output=True,
            timeout=20,
        )
        assert result.returncode == code, (
            args,
            result.returncode,
            result.stderr[:512],
            result.stdout[:120],
        )
        return result.stdout.replace(b"\r\n", b"\n")

    url = "https://example.invalid/a"
    for method in ("propfind", "PROPFIND", "PrOpFiNd"):
        transcript = run("--offline", method, url)
        assert transcript.startswith(b"PROPFIND /a HTTP/1.1\n")
        assert b"\nHost: example.invalid\n" in transcript
    assert json.loads(run("propfind", origin))["method"] == "PROPFIND"
    assert b"Host: example.invalid" in run("--offline", "EXAMPLE.INVALID/a")
    assert b"X-Label: test\n" in run("--offline", url, "X-Label: test ")
    transcript = run("--offline", "://example.invalid/a")
    assert (
        transcript.startswith(b"GET /a HTTP/1.1\n") and b"\nHost: example.invalid\n" in transcript
    )
    assert json.loads(run(origin[4:] + "/shortcut"))["target"] == "/shortcut"
    assert json.loads(run("://:" + origin.rsplit(":", 1)[1] + "/short"))["target"] == "/short"
    text = root / "query.txt"
    text.write_bytes(b"abc\n\n")
    assert run("--offline", url, "q==@query.txt").startswith(b"GET /a?q=abc HTTP/")
    assert json.loads(run("--offline", "-pB", url, "q=@query.txt")) == {"q": "abc\n\n"}
    assert (
        json.loads(run(origin + "/?x=y", "q==@query.txt", "z==+", "q==a b"))["target"]
        == "/?x=y&q=abc&q=a+b&z=%2B"
    )

    for kind in ("basic", "digest", "bearer"):
        assert not run("--offline", "-A", kind, url, code=1)
        assert not run("-A", kind, origin + "/must-not-send", code=1)
    assert b"\nAuthorization: Basic " in run("--offline", "-a", "synthetic:dummy", url)
    bearer = json.loads(run("-Abearer", "-a", "synthetic", origin))
    assert bearer["headers"]["Authorization"] == "Bearer synthetic"
    assert not run("--offline", "--ssl=bogus", url, code=1)
    assert not run("--ssl=bogus", origin + "/must-not-send", code=1)
    assert b"GET /a HTTP/" in run("--offline", "--ssl=tls1.2", url)

    target = origin + "/routing"
    # A local HTTP proxy receives absolute-form paths. A direct connection
    # receives origin-form paths. Both use the same non-forwarding fixture.
    for name in ("http_proxy", "HTTP_PROXY", "ALL_PROXY"):
        assert json.loads(run(target, extra={name: origin}))["target"] == target
    bypass = {"HTTP_PROXY": origin, "NO_PROXY": "127.0.0.1"}
    assert json.loads(run(target, extra=bypass))["target"] == "/routing"
    assert json.loads(run("--proxy=http:" + origin, target, extra=bypass))["target"] == target
    assert (
        json.loads(run(target, extra={"HTTP_PROXY": origin, "REQUEST_METHOD": "GET"}))["target"]
        == "/routing"
    )
    assert (
        json.loads(run(target, extra={"HTTP_PROXY": origin, "http_proxy": ""}))["target"]
        == "/routing"
    )
    assert (
        json.loads(run(target, extra={"HTTP_PROXY": "http://127.0.0.1:1", "http_proxy": origin}))[
            "target"
        ]
        == target
    )
    assert (
        json.loads(run(target, extra={"HTTP_PROXY": origin, "ALL_PROXY": "http://127.0.0.1:1"}))[
            "target"
        ]
        == target
    )
    assert (
        json.loads(
            run("--proxy=http:" + origin, target, extra={"http_proxy": "http://127.0.0.1:1"})
        )["target"]
        == target
    )

    run("--session-read-only", "fresh", origin + "/set")
    assert json.loads(run("--session-read-only", "fresh", origin))["headers"]["Cookie"] == "s=one"
    cookie = json.loads(run("--session", "custom", origin, "Cookie:test=synthetic"))
    assert cookie["headers"]["Cookie"] == "test=synthetic"
    assert json.loads(run("--session", "custom", origin))["headers"]["Cookie"] == "test=synthetic"
    for selectors in (["--verbose", "--body"], ["-bv"], ["-pH", "-b"], ["-hb"]):
        assert run(*selectors, origin + "/plain") == b"OK"
    for reset in ("--no-print", "--no-body", "--no-headers"):
        assert run(reset, "-pH", origin + "/plain") == b"OK"
        assert run("-pH", reset, origin + "/plain") == b"OK"
    assert run("-F", "-Pb", "-pb", origin + "/bounce") == b"OK"
    history = run("-F", "--all", "-Pb", "-pb", origin + "/bounce")
    assert b"redirecting" in history and history.endswith(b"OK")
    markup = run(
        "--offline", "-pB", "--raw", "<p>hello</p>", url, "Content-Type:text/html", pretty="colors"
    )
    assert b"\x1b[" in markup and b"hello" in markup
    for mime, text in (
        ("text/css", "body { color: red; }"),
        ("application/javascript", 'let x = "test";'),
        ("application/x-www-form-urlencoded", "q=hello%20there"),
    ):
        colored = run(
            "--offline", "-pB", "--raw", text, url, "Content-Type:" + mime, pretty="colors"
        )
        assert b"\x1b[" in colored
    for declaration, width in (("", 2), ('<?xml version="1.0"?>', 4)):
        xml = run(
            "--offline",
            "-pB",
            "--format-options=xml.indent:" + str(width),
            "--raw",
            declaration + "<r><a>hello</a></r>",
            url,
            "Content-Type:application/xml",
            pretty="format",
        )
        prefix = declaration + "\n" if declaration else ""
        assert xml.strip() == (prefix + "<r>\n" + " " * width + "<a>hello</a>\n</r>").encode()
    assert (
        run(
            "--offline",
            "-pB",
            "--raw",
            '{"b":2,"a":1}',
            url,
            "Content-Type:text/plain",
            pretty="format",
        ).strip()
        == b'{\n    "a": 1,\n    "b": 2\n}'
    )
    escaped = r'{"z":"\u2603","a":1}'
    formatted = run(
        "--offline",
        "-pB",
        "--unsorted",
        "--raw",
        escaped,
        url,
        "Content-Type:application/json",
        pretty="format",
    )
    assert formatted.strip() == '{\n    "z": "☃",\n    "a": 1\n}'.encode()
    duplicate = run(
        "--offline",
        "-pB",
        "--raw",
        '{"z":1,"a":{"y":3,"x":1},"z":2}',
        url,
        "Content-Type:application/json",
        pretty="format",
    )
    assert (
        duplicate.strip()
        == b'{\n    "a": {\n        "x": 1,\n        "y": 3\n    },\n    "z": 1,\n    "z": 2\n}'
    )
    run("--check-status", origin + "/not-modified", code=3)
    run("--check-status", "--follow", origin + "/not-modified")
    assert run("--max-redirects=0", "-F", origin + "/bounce") == b"OK"
    assert run("--timeout=0", origin + "/plain") == b"OK"
    if native:
        # Native safety extensions and bounded fallback behavior.
        run("--offline", "not.a.method", url, code=2)
        run("--offline", "propfind", "file://example.invalid/a", code=2)
        run("--offline", "propfind", "example.invalid:badport", code=2)
        run("--offline", "propfind", "bare:badport", code=2)
        run("--offline", "propfind", "q==test", code=2)
        assert run("--offline", "localhost", "q==test").startswith(b"GET /?q=test HTTP/")
        run("--offline", "propfind", "http:/example.invalid", code=2)
        run("--offline", "propfind", "https://name:password@example.invalid/a", code=2)
        run("--offline", "propfind", "https://example.invalid:65536/a", code=2)
        run("--offline", "--default-scheme=https", "://", code=2)
        run(
            "--offline",
            "--session-read-only",
            "fresh",
            "https://example.invalid",
            "Cookie:X=1; X=2",
            code=2,
        )
        run("-Abearer", "--auth=   ", origin + "/must-not-send", code=1)
        run("-Abearer", "--auth=hello", "--no-auth", origin + "/must-not-send", code=1)
        run("-Abearer", origin + "/must-not-send", "Authorization:Bearer synthetic", code=1)
        run(
            "--proxy=http:http://127.0.0.1:1",
            origin + "/must-not-send",
            extra={"NO_PROXY": "127.0.0.1"},
            code=1,
        )
        assert (
            json.loads(run("--proxy=http:" + origin, "--proxy-bypass", "127.0.0.1", target))[
                "target"
            ]
            == "/routing"
        )
        run("--offline", "--ssl=tls1.1", url, code=1)
        run("--offline", "--ciphers=", url, code=1)
        run("--offline", "--cert=fake", origin, code=2)
        run("--offline", "--proxy=ftp://example.invalid", url, code=2)
        run("--offline", "--max-headers=0", url, code=2)
        run("--offline", "--max-redirects=-1", url, code=2)
        run("--offline", "--timeout=-1", url, code=2)
        run("--offline", "-Abearer", "--auth=", url, code=1)
        assert run("--offline", "localhost", "foo=bar").startswith(b"POST / HTTP/")
        assert b"Host: localhost" in run("--offline", "localhost", "X-Count:1")
        assert b"Host: localhost" in run("--offline", "localhost", "[0]=one")
        assert b"Host: example.invalid:8443" in run(
            "--offline", "propfind", "example.invalid:8443/resource"
        )
        assert b"Host: localhost:9999" in run("--offline", "propfind", ":9999/resource")
        assert b"Host: [::1]:8000" in run("--offline", "propfind", "[::1]:8000/")
        assert b"Host: example.invalid" in run("--offline", "m-search", url)
        assert run("--offline", "--timeout=0", url).startswith(b"GET /a HTTP/")
        assert b"\x1b[" not in run(
            "--offline",
            "-pB",
            "--raw",
            "<p>x</p>",
            url,
            "Content-Type:text/html",
            pretty="colors",
            extra={"NO_COLOR": "1"},
        )
        assert b"Authorization" not in run("-v", "-b", "-a", "demo:test", origin + "/plain")
        assert run("--body", "-v", "--no-verbose", origin + "/plain") == b"OK"
        assert run("-pH", "--no-headers", origin + "/plain") == b"OK"
    print("PASS terminal behavior contract", "Rill" if native else "HTTPie 3.2.4")


def compare(binary, reference, root, origin):
    environment = {
        "PATH": "/usr/bin:/bin",
        "HOME": str(root),
        "RILL_HTTP_CONFIG_DIR": str(root / "isolated-native"),
        "HTTPIE_CONFIG_DIR": str(root / "isolated-reference"),
        "LC_ALL": "en_US.UTF-8",
    }

    def invoke(cmd):
        return subprocess.run(
            cmd, input=b"", capture_output=True, timeout=20, env=environment, cwd=root, check=True
        ).stdout

    assert invoke([reference, "--version"]).strip() == b"3.2.4"
    check_contract([reference], root, origin, native=False)

    def options(*cmd):
        exported = json.loads(invoke([*cmd, "cli", "export-args"]))
        return [
            set(arg["options"]) for group in exported["spec"]["groups"] for arg in group["args"]
        ]

    def choices(*cmd):
        groups = json.loads(invoke([*cmd, "cli", "export-args"]))["spec"]["groups"]
        return {
            arg["options"][0]: set(arg.get("choices", []))
            for group in groups
            for arg in group["args"]
        }

    source = choices(reference.with_name("httpie"))
    target = choices(binary, "httpie")
    for key in ("--style", "--pretty", "--auth-type"):
        assert source[key] and source[key] <= target[key], key
    upstream = options(reference.with_name("httpie"))
    native = options(binary, "httpie")
    for item in upstream:
        assert any(item <= group for group in native), item
    print(f"PASS {len(upstream)} HTTPie 3.2.4 argument groups and aliases")
    cases = [
        ["PROPFIND", origin + "/items", "X-Tag:one", "X-Tag:two"],
        [origin + "/tags", "[]=one", "[]=two"],
        [origin + "/sparse", "[0]=first", "[3]=last"],
        ["-xx", origin + "/payload", "user[tags][]=entry", "user[id]:=12"],
        ["-f", origin + "/form", "name=Rill", "tag=first", "tag=second"],
        ["GET", origin + "/get", "--raw", "example"],
        ["--chunked", origin + "/transfer", "--raw", "example"],
        ["--path-as-is", origin + "/a/../b", "q==value", "q==second"],
        ["--auth-type", "bearer", "--auth", "hello", origin + "/auth"],
        ["-F", origin + "/redirect"],
        [origin + "/escaping", r"q\=x==a\@b", r"foo\:name=\@text", r"path=C:\new"],
        [origin + "/a/../b//e%2Ff", "X-Tag:one", r"X-Tag:two\:extra"],
    ]
    for case in cases:
        flags = ["--body", "--pretty=none", "--ignore-netrc", "--ignore-stdin", *case]
        actual = json.loads(invoke([binary, "http", *flags]))
        expected = json.loads(invoke([reference, *flags]))
        for field in ("method", "target", "values"):
            assert actual[field] == expected[field], (case, field, actual[field], expected[field])

        def decoded(record):
            payload = base64.b64decode(record["data"])
            if "--raw" not in case and record["headers"].get("Content-Type", "").startswith(
                "application/json"
            ):
                return json.loads(payload)
            return payload

        assert decoded(actual) == decoded(expected), case
        if "--raw" in case:
            assert actual["headers"].get("Content-Type") == expected["headers"].get("Content-Type")
        for field in ("Authorization", "Content-Encoding", "Transfer-Encoding"):
            assert actual["headers"].get(field) == expected["headers"].get(field), (case, field)
    print(f"PASS {len(cases)} HTTPie 3.2.4 terminal request comparisons")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cli", type=Path)
    parser.add_argument("--tls-directory", type=Path)
    parser.add_argument("--httpie", type=Path, default=os.environ.get("RILL_TEST_HTTPIE_PATH"))
    args = parser.parse_args()
    with (
        tempfile.TemporaryDirectory() as tmp,
        ThreadingHTTPServer(("127.0.0.1", 0), Receiver) as server,
        ThreadingHTTPServer(("127.0.0.1", 0), Receiver) as other,
    ):
        server.other = f"http://127.0.0.1:{other.server_port}/target"
        server.unexpected = threading.Event()
        for instance in (server, other):
            threading.Thread(target=instance.serve_forever, daemon=True).start()
        try:
            check(
                args.cli.resolve(),
                Path(tmp),
                f"http://127.0.0.1:{server.server_port}",
                args.tls_directory,
            )
            assert server.head_payload == b"hello"
            check_contract(
                [args.cli.resolve(), "http"],
                Path(tmp),
                f"http://127.0.0.1:{server.server_port}",
                native=True,
            )
            if args.httpie:
                compare(
                    args.cli.resolve(),
                    args.httpie.resolve(),
                    Path(tmp),
                    f"http://127.0.0.1:{server.server_port}",
                )
            assert not server.unexpected.is_set(), (
                "Invalid TLS or authentication options sent a request"
            )
        finally:
            server.shutdown()
            other.shutdown()


if __name__ == "__main__":
    main()
