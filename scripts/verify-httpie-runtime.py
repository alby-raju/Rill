#!/usr/bin/env python3
"""Exercise explicitly delegated HTTPie 3.2.4 with a disposable local plugin."""

import argparse
import base64
import hashlib
import json
import subprocess
import tempfile
import zipfile
from pathlib import Path

ENTRY_POINTS = """[httpie.plugins.auth.v1]
fixture = rill_demo:FixtureAuth
[httpie.plugins.transport.v1]
fixture = rill_demo:FixtureTransport
[httpie.plugins.converter.v1]
fixture = rill_demo:FixtureConverter
[httpie.plugins.formatter.v1]
fixture = rill_demo:FixtureFormatter
"""

# An in-memory adapter returns a binary response only if the auth hook ran.
# Neither the native sender nor a loopback service can synthesize this result.
PLUGIN = r"""
import io
import requests
from httpie.plugins import AuthPlugin, TransportPlugin, ConverterPlugin, FormatterPlugin
from urllib3.response import HTTPResponse

class FixtureAuth(AuthPlugin):
    name = "Fixture auth"
    auth_type = "rill-fixture"
    auth_require = False

    def get_auth(self, username=None, password=None):
        def apply(request):
            request.headers["X-Auth-Test"] = "auth-ok"
            return request
        return apply

class FixtureTransport(TransportPlugin):
    name = "Fixture transport"
    prefix = "https://plugin.invalid/"

    def get_adapter(self):
        class InMemory(requests.adapters.BaseAdapter):
            def send(self, request, **kwargs):
                response = requests.Response()
                response.status_code = 200
                response.reason = "OK"
                response.url = request.url
                response.request = request
                response.headers["Content-Type"] = "application/x-rill-test"
                payload = b"\x00transport-ok " + request.headers["X-Auth-Test"].encode()
                response.raw = HTTPResponse(body=io.BytesIO(payload), preload_content=False)
                return response

            def close(self):
                pass
        return InMemory()

class FixtureConverter(ConverterPlugin):
    name = "Fixture converter"

    @classmethod
    def supports(cls, mime):
        return mime == "application/x-rill-test"

    def convert(self, body):
        return "text/plain", "conversion-ok " + body[1:].decode()

class FixtureFormatter(FormatterPlugin):
    name = "Fixture formatter"

    def format_body(self, content, mime):
        return "format-ok " + content
"""


def verify(cli, runtime, home):
    profile = home / "profile"
    env = {
        "HOME": str(home),
        "HTTPIE_CONFIG_DIR": str(profile),
        "RILL_HTTP_CONFIG_DIR": str(home / "native"),
        "LANG": "en_US.UTF-8",
        "PIP_DISABLE_PIP_VERSION_CHECK": "1",
        "PIP_CONFIG_FILE": "/dev/null",
        "PIP_NO_INDEX": "1",
        "PIP_NO_CACHE_DIR": "1",
        "PIP_NO_DEPS": "1",
        "PIP_FIND_LINKS": home.as_uri(),
        "ALL_PROXY": "http://127.0.0.1:1",
    }

    def run(*args):
        result = subprocess.run(
            [cli, "httpie", "--runtime-dir", runtime, *args],
            cwd=home,
            env=env,
            input=b"",
            capture_output=True,
            timeout=15,
            check=True,
        )
        return result.stdout.decode("utf-8").strip()

    if run("http", "--version") != "3.2.4":
        raise ValueError("Use an isolated HTTPie 3.2.4 virtual environment.")
    libraries = list((runtime.parent / "lib").glob("python*/site-packages/httpie-3.2.4.dist-info"))
    if len(libraries) != 1:
        raise ValueError("Expected exactly one HTTPie 3.2.4 virtual environment.")
    packages = profile / "plugins" / libraries[0].parent.relative_to(runtime.parent)

    # Only a local dependency-free wheel is visible to the disposable plugin manager.
    def fixture(version):
        stem = f"rill_demo-{version}"
        info = stem + ".dist-info"
        entries = {
            "rill_demo.py": PLUGIN,
            info + "/entry_points.txt": ENTRY_POINTS,
            info + "/METADATA": f"Metadata-Version: 2.1\nName: rill-demo\nVersion: {version}\n",
            info + "/WHEEL": "Wheel-Version: 1.0\nRoot-Is-Purelib: true\nTag: py3-none-any\n",
        }
        record = []
        with zipfile.ZipFile(home / (stem + "-py3-none-any.whl"), "x") as wheel:
            for path, content in entries.items():
                data = content.encode()
                digest = (
                    base64.urlsafe_b64encode(hashlib.sha256(data).digest()).decode().rstrip("=")
                )
                record.append(f"{path},sha256={digest},{len(data)}\n")
                wheel.writestr(path, data)
            wheel.writestr(info + "/RECORD", "".join(record) + info + "/RECORD,,\n")

    fixture("1.0")
    run("httpie", "plugins", "install", "rill-demo")
    assert (packages / "rill_demo-1.0.dist-info").is_dir()
    fixture("2.0")
    run("httpie", "plugins", "upgrade", "rill-demo")
    assert (packages / "rill_demo-2.0.dist-info").is_dir()
    assert not (packages / "rill_demo-1.0.dist-info").exists()
    listed = run("httpie", "plugins", "list")
    for hook in ("auth", "transport", "converter", "formatter"):
        assert f"httpie.plugins.{hook}.v1" in listed, hook
    output = run(
        "https",
        "--ignore-stdin",
        "--ignore-netrc",
        "--pretty=format",
        "-A",
        "rill-fixture",
        "--body",
        "plugin.invalid/",
    )
    assert output == "format-ok conversion-ok transport-ok auth-ok", output
    run("httpie", "plugins", "uninstall", "rill-demo")
    assert not (packages / "rill_demo.py").exists()
    assert "rill-demo" not in run("httpie", "plugins", "list")
    sessions = profile / "sessions" / "example.test"
    sessions.mkdir(parents=True, exist_ok=True)
    original = {
        "__meta__": {"httpie": "3.0.0", "about": "temporary fixture"},
        "auth": {"type": "basic", "username": "test", "password": "synthetic"},
        "cookies": {"sample": {"value": "one", "path": "/", "secure": True}},
        "headers": {"X-Demo": "test"},
    }
    for name in ("first", "second"):
        (sessions / f"{name}.json").write_text(json.dumps(original))
    run("httpie", "cli", "sessions", "upgrade", "--bind-cookies", "example.test", "first")
    assert json.loads((sessions / "second.json").read_text()) == original
    run("httpie", "cli", "sessions", "upgrade-all", "--bind-cookies")
    for name in ("first", "second"):
        updated = json.loads((sessions / f"{name}.json").read_text())
        assert updated["__meta__"]["httpie"] == "3.2.4"
        assert updated["auth"] == original["auth"]
        assert updated["headers"] == [{"name": "X-Demo", "value": "test"}]
        cookie = updated["cookies"][0]
        assert cookie["domain"] == "example.test" and cookie["secure"]
        assert cookie["name"] == "sample" and cookie["value"] == "one"
    upgraded = sessions / "first.json"
    upgraded.chmod(0o600)
    before = upgraded.read_bytes()
    scope = ["--session", "imported", "--origin", "https://example.test"]
    for action in [["import", "--file", upgraded], ["inspect"]]:
        result = subprocess.run(
            [cli, "httpie", "cli", "sessions", *action, *scope],
            cwd=home,
            env=env,
            input=b"",
            capture_output=True,
            timeout=10,
            check=True,
        )
        assert b"synthetic" not in result.stdout + result.stderr
        masked = json.loads(result.stdout)
        assert {f["name"] for f in masked["headers"]} == {"authorization", "x-demo"}
        assert masked["cookies"] == [{"name": "sample", "value": "[redacted]"}]
        assert upgraded.read_bytes() == before
    # Create a real current-format record through HTTPie's own offline sender.
    run(
        "http",
        "--ignore-stdin",
        "--ignore-netrc",
        "--offline",
        "--session",
        "digest",
        "--auth-type",
        "digest",
        "--auth",
        "demo:private-value",
        "https://example.test",
        "User-Agent:synthetic-agent",
        "Accept:application/test",
    )
    record = sessions / "digest.json"
    record.chmod(0o600)
    target = home / "native" / "digest.rill"
    result = subprocess.run(
        [
            cli,
            "httpie",
            "cli",
            "sessions",
            "import",
            "--session",
            target,
            "--origin",
            "https://example.test",
            "--file",
            record,
        ],
        cwd=home,
        env=env,
        input=b"",
        capture_output=True,
        timeout=10,
        check=True,
    )
    assert b"private-value" not in result.stdout + result.stderr + target.read_bytes()
    assert {row["name"] for row in json.loads(result.stdout)["headers"]} == {
        "accept",
        "user-agent",
        "authorization",
    }
    before_preview = target.read_bytes()
    preview = subprocess.run(
        [cli, "https", "--offline", "--ignore-netrc", "--session", target, "example.test"],
        cwd=home,
        env=env,
        input=b"",
        capture_output=True,
        timeout=10,
        check=True,
    )
    assert b"user-agent: synthetic-agent" in preview.stdout.lower()
    assert b"accept: application/test" in preview.stdout.lower()
    assert b"private-value" not in preview.stdout + preview.stderr
    assert before_preview == target.read_bytes()
    print(
        "PASS HTTPie 3.2.4 discovery, four hooks, both session upgrades and native Basic and Digest import."
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rill", type=Path, required=True)
    parser.add_argument("--runtime-dir", type=Path, required=True)
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="rill-runtime-") as directory:
        verify(options.rill.absolute(), options.runtime_dir, Path(directory))
