"""Exercise terminal options against disposable local services, never a user's CLI configuration."""

import argparse
import base64
import json
import os
import pty
import select
import signal
import subprocess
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
        elif self.path in ("/redirect", "/elsewhere"):
            self.send_response(302)
            self.send_header(
                "Location", self.server.other if self.path == "/elsewhere" else "/result"
            )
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
    assert captured["target"] == "/custom?tag=hello%20world&tag=two"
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
    netrc = root / "private-netrc"
    netrc.write_text("machine 127.0.0.1 login user password password\n")
    netrc.chmod(0o600)
    assert "Authorization" in exchange("--netrc-file", netrc, origin)["headers"]
    assert (
        "Authorization" not in exchange("--netrc-file", netrc, origin, "Authorization:")["headers"]
    )
    authproxy = origin.replace("http://", "http://demo:example@")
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
    assert b"HTTP/1.0 302" in run("-F", "-P", "h", "-b", origin + "/redirect")
    assert b"\\u001B" in run(
        "--offline", "--pretty=colors", origin, "Content-Type:text/plain", "--raw", "\x1b"
    )
    assert b"\x1b[35m" in run("--offline", "--pretty=colors", "-s", "monokai", origin)
    assert b"\x1b[" not in run("--offline", "--pretty=colors", "-s", "bw", origin)
    for option, keys in (("--unsorted", ["z", "a"]), ("--sorted", ["a", "z"])):
        value = exchange("--offline", "-pB", "--pretty=format", option, origin, "z=1", "a=2")
        assert list(value) == keys
    run("--max-headers=1", origin, status=3)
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
    run("-dco", out, origin + "/continue", status=3)
    assert out.read_bytes() == b"oops"
    run("--session", "sample", origin + "/set")
    session_file = next((root / "sessions").glob("*.rill"))
    before = session_file.read_bytes()
    assert b"s=one" not in before
    assert exchange("--session-read-only", "sample", origin)["headers"]["Cookie"] == "s=one"
    assert before == session_file.read_bytes()
    config = root / "config.json"
    config.write_text(json.dumps({"default_options": ["--offline", "--pretty=none"]}))
    assert b"GET /" in run(origin)
    assert exchange("--no-offline", origin)["method"] == "GET"
    assert exchange("--no-config", origin)["method"] == "GET"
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
            status=3,
        )
        run("--ignore-netrc", secure, status=3)
        run(
            "--verify",
            tls / "ca.pem",
            "--cert",
            tls / "client.pem",
            "--cert-key",
            tls / "client-encrypted.pem",
            "--cert-key-pass",
            " rill-fixture ",
            "--check-status",
            "https://localhost:18751/client-rsa",
        )
        session = ["--verify", tls / "ca.pem"]
        echo = secure + "session-echo"
        exchange(
            *session, "--session", "saved", echo, "X-Remember:present", "-Abearer", "-a", "secret"
        )
        saved = exchange(*session, "--session-read-only", "saved", echo)["headers"]
        saved = {key.lower(): value for key, value in saved.items()}
        assert saved["x-remember"] == "present" and saved["authorization"] == "Bearer secret"
        run(*session, "--session-read-only", "missing", echo, status=2)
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
            cmd, input=b"", capture_output=True, timeout=10, env=environment, cwd=root, check=True
        ).stdout

    assert invoke([reference, "--version"]).strip() == b"3.2.4"

    def options(*cmd):
        exported = json.loads(invoke([*cmd, "cli", "export-args"]))
        return [
            set(arg["options"]) for group in exported["spec"]["groups"] for arg in group["args"]
        ]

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
            if args.httpie:
                compare(
                    args.cli.resolve(),
                    args.httpie.resolve(),
                    Path(tmp),
                    f"http://127.0.0.1:{server.server_port}",
                )
        finally:
            server.shutdown()
            other.shutdown()


if __name__ == "__main__":
    main()
