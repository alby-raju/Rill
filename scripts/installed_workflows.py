"""Run file, cookie and investigation workflows against a private Apache mTLS service."""

import argparse
import hashlib
import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

HERE = Path(__file__).resolve().parent
HTTPD = "/usr/sbin/httpd"
LABEL = "Visible\x1b[2J\u202e<img>"
HOSTILE = 'PRIVATE</script><img src=x onerror="alert(1)">'
STEPS = [
    ("account/before", "-"),
    ("login", "-"),
    ("account/refresh", "JSESSIONID=PRIVATE-first"),
    ("outside", "-"),
    ("account/info", "JSESSIONID=PRIVATE-next"),
    ("account/logout", "JSESSIONID=PRIVATE-next"),
    ("account/after", "-"),
    ("account/login", "-"),
]
COOKIES = {
    "login": "PRIVATE-first",
    "account/refresh": "PRIVATE-next",
    "account/logout": "expired; Max-Age=0",
    # Leave a live cookie behind to detect persistence in the next process.
    "account/login": "PRIVATE-leftover",
}


def write(file, data):
    file.write_text(json.dumps(data), encoding="utf-8")
    return file


def wait_until(predicate):
    for _ in range(200):
        if predicate():
            return
        time.sleep(0.05)
    raise TimeoutError("Service did not reach expected state")


@contextmanager
def apache(root):
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    document = root / "public"
    (document / "account").mkdir(parents=True)
    for path, _ in STEPS:
        file = write(document / path, {"message": HOSTILE, "count": 1})
        # Apache changes a newly written file's weak ETag to strong at a clock
        # boundary. Fix the fixture mtime so the two trials really are identical.
        os.utime(file, (1700000000, 1700000000))
    # Relative paths are rooted in a private ServerRoot. No system configuration,
    # trust database, installed service or privileged port is used.
    modules = ("mpm_prefork", "unixd", "authz_core", "log_config", "headers", "ssl")
    if any(char in str(document) for char in ('"', "\n", "\r", "\\", "$")):
        raise ValueError("Unsupported characters in temporary directory")
    config = [f"LoadModule {name}_module /usr/libexec/apache2/mod_{name}.so" for name in modules]
    config.append(f"""
ServerName localhost
Listen 127.0.0.1:{port}
PidFile httpd.pid
ErrorLog error.log
DefaultRuntimeDir .
DocumentRoot public
<Directory />
    Require all denied
</Directory>
<Directory "{document}">
    Require all granted
    ForceType application/json
</Directory>
SSLEngine on
SSLProtocol -all +TLSv1.2
SSLCertificateFile server.pem
SSLCertificateKeyFile server.key
SSLCACertificateFile ca.pem
SSLVerifyClient require
CustomLog access.log "%U|%{{SSL_CLIENT_VERIFY}}x|%{{Cookie}}i|%{{X-Check}}i|%{{X-Seed}}i"
""")
    for path, cookie in COOKIES.items():
        config.append(
            f'<Location "/{path}">\nHeader always set Set-Cookie "JSESSIONID={cookie}; Path=/account; Secure; HttpOnly"\n</Location>'
        )
    (root / "httpd.conf").write_text("\n".join(config))
    with subprocess.Popen(
        [HTTPD, "-X", "-d", root, "-f", "httpd.conf"],
        cwd=root,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
    ) as server:
        try:

            def ready():
                if server.poll() is not None:
                    raise RuntimeError(server.stderr.read().decode()[:512])
                return (root / "httpd.pid").exists()

            wait_until(ready)
            yield f"https://localhost:{port}", document
        finally:
            if server.poll() is None:
                server.terminate()
                try:
                    server.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()


def collection(base):
    def item(path):
        return {
            "name": LABEL,
            "request": {
                "method": "GET",
                "url": base + "/" + path,
                "header": [
                    {
                        "key": "X-Check",
                        "value": "{{fallback}}.{{blank}}.{{row}}.{{a}}.{{b}}.{{c}}.{{d}}",
                    },
                    {"key": "X-Seed", "value": "{{$uuid}}"},
                ],
            },
        }

    excluded = item("never")
    excluded["event"] = [{"listen": "test", "script": {"exec": ["pm.PRIVATE();"]}}]
    return {
        "info": {
            "name": LABEL,
            "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
        },
        "variable": [{"key": "blank", "value": "wrong"}, {"key": "row", "value": "wrong"}],
        "item": [excluded, {"name": "Login", "item": [item(path) for path, _ in STEPS]}],
    }


def native_file(inputs, base):
    # A checked-in workspace written independently of the current CLI.
    data = json.loads((HERE.parent / "verification/materials/rill-workspace.json").read_text())
    data["requests"] = data["requests"][:3]
    for request, path in zip(data["requests"], ("account/before", "login", "never")):
        request.update(url="{{base_url}}/" + path, bodyContains="", assertions=[], name=LABEL)
        request["headers"] = [
            {
                "id": request["id"],
                "name": "X-Check",
                "value": "{{secret:ci-token}}",
                "enabled": True,
            }
        ]
    data["requests"][-1]["collectionID"] = data["collections"][1]["id"]
    data["requests"][-1]["url"] = base + "/never"
    return write(inputs / "Native workspace.json", data)


def verify(binary, root, materials, base, document, httpie):
    inputs = root / "Input files"
    inputs.mkdir()
    native = native_file(inputs, base)
    source = write(inputs / "Login workflow.json", collection(base))
    write(
        inputs / "Globals.json",
        {"_postman_variable_scope": "globals", "values": [{"key": "fallback", "value": "global"}]},
    )
    write(
        inputs / "Environment.json",
        {
            "_postman_variable_scope": "environment",
            "values": [
                {"key": "fallback", "value": "wrong", "enabled": False},
                {"key": "blank", "value": ""},
                {"key": "row", "value": "wrong"},
                *({"key": key, "value": "wrong"} for key in "abcd"),
            ],
        },
    )
    config = write(
        inputs / "Policy.json",
        {
            "kind": "rill.run-config",
            "schemaVersion": 1,
            "options": {
                "folder": "/Login",
                "environment-file": "Environment.json",
                "globals": "Globals.json",
                "seed": "23456",
                "deadline": "30",
            },
            "flags": {"cookies": True},
        },
    )
    rows = [{"row": name, "a": "wrong"} for name in ("one", "two")]
    data = write(inputs / "Rows.json", rows)
    csv = inputs / "Rows.csv"
    csv.write_text("row,a\r\none,wrong\r\ntwo,wrong\r\n")
    identity = [
        "--ca-cert",
        materials / "ca.pem",
        "--ssl-client-origin",
        base,
        "--ssl-client-cert",
        materials / "client.pem",
        "--ssl-client-key",
        materials / "client.key",
    ]
    environment = {
        "HOME": str(root),
        "PATH": "/usr/bin:/bin",
        "RILL_SECRET_CI_TOKEN": "PRIVATE-token",
        "NO_PROXY": "localhost,127.0.0.1",
    }
    log = materials / "access.log"

    def records():
        return [row.split("|") for row in log.read_text().splitlines()]

    def digest():
        files = [*inputs.iterdir(), *materials.glob("*.pem"), *materials.glob("*.key")]
        return {p: hashlib.sha256(p.read_bytes()).digest() for p in files}

    def command(*args, code=0):
        result = subprocess.run(
            [binary, *args], env=environment, cwd=root, capture_output=True, timeout=45
        )
        assert b"PRIVATE" not in result.stderr + result.stdout
        assert b"\x1b" not in result.stdout and "\u202e".encode() not in result.stdout
        assert result.returncode == code, (
            args[0],
            result.returncode,
            result.stderr[:400],
            result.stdout[:400],
        )
        return result.stdout

    def report(file):
        content = (root / file).read_bytes()
        assert b"PRIVATE" not in content and base.encode() not in content
        return json.loads(content)

    snapshot = digest()
    overrides = [part for key in "abcd" for part in ("--env-var", key + "=" + key.upper())]
    postman = ["run", source, *identity, "--config", config, *overrides]
    native_run = [
        "run",
        native,
        "--format",
        "native",
        "--environment",
        "Verification local",
        "--collection",
        "Kit — Smoke",
        "--env-var",
        "base_url=" + base,
        *identity,
    ]
    command("preflight", source, "--json", code=2)
    command("run", source, *identity, "--json", code=2)
    command(*postman, "--report", source, code=2)
    command(*native_run, "--report", native, code=2)
    command(*native_run, "--dry-run", "--json")
    command(*postman, "--iteration-data", csv, "--dry-run", "--json")
    assert not records()
    # Trusting the fixture CA alone is insufficient. Likewise a valid client
    # identity does not permit trusting the fixture without its scoped CA.
    command(
        "run",
        source,
        "--config",
        config,
        "--iteration-data",
        csv,
        *overrides,
        *identity[:2],
        code=3,
    )
    command(
        "run",
        source,
        "--config",
        config,
        "--iteration-data",
        csv,
        *overrides,
        *identity[2:],
        code=3,
    )
    assert not records()

    def check_login(observed, carry=False):
        expected = [("/" + path, "SUCCESS", token) for path, token in STEPS]
        if carry:
            expected[0] = (expected[0][0], "SUCCESS", "JSESSIONID=PRIVATE-leftover")
        assert [(path, verify, value) for path, verify, value, *_ in observed] == expected, observed

    # A fresh CLI process for every trial. The second row deliberately shares
    # the previous row's end-of-session cookie, the next process must not.
    def trial(label, path):
        start = len(records())
        out = command(
            *postman,
            "--iteration-data",
            path,
            "--report",
            label + ".json",
            "--detail",
            "--comparison-output",
            label + ".raw",
        )
        assert b"PASSED" in out and b"Request visits" in out
        result = report(label + ".json")
        observed = records()[start:]
        assert result["passed"] and len(result["outcomes"]) == len(observed) == 2 * len(STEPS)
        check_login(observed[: len(STEPS)])
        again = observed[len(STEPS) :]
        check_login(again, carry=True)
        for index, row in enumerate(observed):
            assert row[3] == "global.." + rows[index // len(STEPS)]["row"] + ".A.B.C.D"
        return [row[4] for row in observed]

    seeds = trial("baseline", data)
    assert len(set(seeds)) == len(seeds)
    assert trial("repeat", csv) == seeds
    same = json.loads(
        command("report-diff", "baseline.raw", "repeat.raw", "--latency-floor", "60000", "--json")
    )
    assert same["complete"] and not same["changed"]
    write(document / "account/info", {"message": HOSTILE + "changed", "count": 2})
    assert trial("candidate", data) == seeds
    diff = ["report-diff", "baseline.raw", "candidate.raw", "--latency-floor", "60000"]
    comparison = json.loads(command(*diff, "--json", "--raw-html-diff", "drift.html", code=4))
    changed = [item for item in comparison["changes"] if item.get("bodyChanged")]
    assert comparison["complete"] and len(changed) == 2
    assert all(item["sourceLocation"] == "/item/1/item/4" for item in changed)
    html = (root / "drift.html").read_text()
    assert "&lt;img" in html and "<img" not in html and "/message" in html
    command(
        *postman, "--iteration-data", csv, "--report", "summary.html", "--report-format", "html"
    )
    summary = (root / "summary.html").read_text()
    assert (
        "PRIVATE" not in summary
        and "<img>" not in summary
        and "--folder-pointer /item/1" in summary
    )
    start = len(records())
    command(*native_run, "--report", "native.json")
    assert report("native.json")["passed"]
    assert records()[start:] == [
        ["/" + path, "SUCCESS", "-", "PRIVATE-token", "-"] for path in ("account/before", "login")
    ]
    for i, run in enumerate((native_run, [*postman, "--iteration-data", csv])):
        start = len(records())
        with subprocess.Popen(
            [binary, *run, "--delay", "8000", "--report", f"cancel{i}.json"],
            env=environment,
            cwd=root,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        ) as child:
            try:
                wait_until(lambda: len(records()) > start)
                child.send_signal(signal.SIGINT)
                output, error = child.communicate(timeout=8)
                assert child.returncode == 130 and b"PRIVATE" not in output + error
            finally:
                if child.poll() is None:
                    child.kill()
        assert len(records()) == start + 1 and report(f"cancel{i}.json")["cancelled"]
    command(
        *native_run, "--delay", "3000", "--deadline", "0.25", "--report", "deadline.json", code=3
    )
    assert report("deadline.json")["timedOut"]
    if httpie:
        assert (
            subprocess.check_output(
                [httpie, "--version"], env=environment, cwd=root, timeout=10
            ).strip()
            == b"3.2.4"
        )
        start = len(records())
        for path, _ in STEPS:
            output = subprocess.check_output(
                [
                    httpie,
                    "--ignore-stdin",
                    "--body",
                    "--pretty=none",
                    "--check-status",
                    "--verify",
                    materials / "ca.pem",
                    "--cert",
                    materials / "client.pem",
                    "--cert-key",
                    materials / "client.key",
                    "--session",
                    root / "HTTPie session.json",
                    base + "/" + path,
                ],
                cwd=root,
                env={**environment, "HTTPIE_CONFIG_DIR": str(root / "httpie")},
                timeout=12,
            )
            assert json.loads(output)["message"].startswith(HOSTILE)
        check_login(records()[start:])
    assert snapshot == digest()
    return {
        "requests": len(records()),
        "service": subprocess.check_output([HTTPD, "-v"], text=True).splitlines()[0],
        "httpieCompared": bool(httpie),
        "result": "passed",
    }


def run(binary, root, materials, httpie=None):
    work = root / "Session investigation"
    work.mkdir()
    with apache(materials) as (base, document):
        return verify(binary, work, materials, base, document, httpie)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True, type=Path)
    parser.add_argument("--httpie", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="Rill service ") as directory:
        root = Path(directory)
        tls = root / "TLS inputs"
        subprocess.run(
            [sys.executable, HERE / "tls-fixture.py", tls, "--materials-only"],
            check=True,
            timeout=45,
        )
        print(json.dumps(run(args.cli.resolve(strict=True), root, tls, args.httpie), indent=2))
