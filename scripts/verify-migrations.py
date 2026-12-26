"""Migrate synthetic JSON exports in isolation and compare loopback requests with recorded traffic."""

import argparse
import base64
import hashlib
import json
import os
import subprocess
import tempfile
import threading
import zipfile
from email import policy
from email.parser import BytesParser
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

# Stock postman-collection 5.3.1 emitted this SDK file. Newman 6.2.3 sent the three
# requests below with only the port replaced. No npm runtime or user inputs in CI.
SDK = Path(__file__).resolve().parent / "migration" / "sdk-collection.json"
SDK_DIGEST = "dd86e1363c999c4cc59f16c3d1b746ed822ad24e96a5d1f307329619230dd117"
REFERENCE = [
    ("GET", "/catalog/lime%20tea?tag=a%2Bb&tag=2&flag", "first", "", ""),
    ("POST", "/catalog", "second", "application/json", '{"test":"PRIVATE_☕"}'),
    ("POST", "/form", "third", "application/x-www-form-urlencoded", "tag=1&tag=2"),
]


class Capture(BaseHTTPRequestHandler):
    def do_GET(self):
        size = int(self.headers.get("Content-Length", 0))
        assert 0 <= size < 1024
        raw = self.rfile.read(size)
        mime = self.headers.get("Content-Type", "")
        if mime.startswith("multipart/form-data;"):
            message = BytesParser(policy=policy.default).parsebytes(
                b"Content-Type: " + mime.encode("ascii") + b"\r\n\r\n" + raw
            )
            assert message.is_multipart() and not message.defects
            mime = "multipart/form-data"
            payload = [
                (
                    part.get_param("name", header="content-disposition"),
                    part.get_filename(),
                    part.get_payload(decode=True),
                )
                for part in message.iter_parts()
            ]
        else:
            payload = raw if mime == "application/octet-stream" else raw.decode("utf-8")
        self.server.received.append(
            (self.command, self.path, self.headers.get("X-Demo", ""), mime, payload)
        )
        self.send_response(200)
        self.send_header("Content-Length", "2")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(b"{}")

    do_HEAD = do_GET
    do_POST = do_GET

    def log_message(self, *args):
        pass


def fixtures(port):
    source = SDK.read_bytes()
    if hashlib.sha256(source).hexdigest() != SDK_DIGEST:
        raise ValueError("SDK fixture changed. Capture a fresh independent reference.")
    collection = json.loads(source)
    for item in collection["item"][0]["item"]:
        item["request"]["url"]["port"] = str(port)
    yield "postman", collection, REFERENCE, "/item/0/item/1", "body"

    base = f"http://127.0.0.1:{port}"
    rows = []
    for method, path, header, mime, payload in REFERENCE[:2]:
        body = (
            {"type": "text", "text": {"value": payload, "format": mime}}
            if payload
            else {"type": "none"}
        )
        rows.append(
            {
                "name": "PRIVATE_same",
                "url": base + path,
                "method": method,
                "headers": [{"name": "X-Demo", "value": header, "enabled": True}],
                "auth": {"type": "none"},
                "pathParams": [],
                "queryParams": [],
                "body": body,
            }
        )
    # Use an active path row to reproduce Newman's percent-encoded segment. The
    # existing raw query must still reach the server in its original order.
    rows[0]["url"] = rows[0]["url"].replace("/lime%20tea?", "/:item?")
    rows[0]["pathParams"] = [{"name": "item", "value": "lime tea", "enabled": True}]
    group = {"name": "PRIVATE_group", "auth": {"type": "none"}, "requests": rows[:1]}
    environment = {
        "name": "PRIVATE_env",
        "isDefault": False,
        "isLocalOnly": True,
        "variables": [{"name": "base", "value": "PRIVATE_value", "isSecret": False}],
    }
    workspace = {
        "name": "PRIVATE_space",
        "collections": [group],
        "drafts": rows[1:],
        "environments": [environment],
    }
    for shape, entry, expected, path, key in [
        ("workspace", workspace, REFERENCE[:2], "/entry/drafts/0", "body"),
        ("request", rows[1], REFERENCE[1:2], "/entry", "body"),
        ("collection", group, REFERENCE[:1], "/entry/requests/0", "method"),
        ("environment", environment, [], "/entry/variables/0", "value"),
    ]:
        meta = {"format": "httpie", "version": "1.0.0", "contentType": shape}
        yield "httpie." + shape, {"entry": entry, "meta": meta}, expected, path, key

    legacy = {
        "_type": "export",
        "__export_format": 4,
        "resources": [
            {"_type": "workspace", "_id": "PRIVATE_workspace", "name": "PRIVATE_space"},
            {
                "_type": "request",
                "_id": "PRIVATE_request",
                "parentId": "PRIVATE_workspace",
                "name": "PRIVATE_example",
                "method": "POST",
                "url": base + "/catalog",
                "headers": [{"name": "X-Demo", "value": "second"}],
                "body": {"mimeType": "application/json", "text": REFERENCE[1][4]},
            },
        ],
    }
    yield "insomnia", legacy, REFERENCE[1:2], "/resources/1", "body"

    request = {
        "method": "POST",
        "url": base + "/catalog",
        "headers": [{"name": "X-Demo", "value": "second"}],
        "postData": {"mimeType": "application/json", "text": REFERENCE[1][4]},
    }
    har = {"log": {"version": "1.2", "entries": [{"request": request}]}}
    yield "har", har, REFERENCE[1:2], "/log/entries/0", "postData"


def verify_browser_exchange(cli, root, server):
    # Exercise the same bounded command used by /v1/tools without a live service.
    server.received.clear()

    def tool(op, code=0, **values):
        request = json.dumps({"op": op, **values}).encode()
        result = subprocess.run(
            [cli, "web-tools"], cwd=root, input=request, capture_output=True, timeout=12
        )
        assert result.returncode == code, (op, result.returncode, result.stderr)
        assert b"WEB_PRIVATE" not in result.stdout + result.stderr
        if code:
            assert not result.stdout
            return None
        return json.loads(result.stdout)

    for kind in ("postman", "insomnia"):
        for ext in ("json", "zip"):
            source = root / f"{kind}-path.{ext}"
            if ext == "zip":
                text = base64.b64encode(source.read_bytes()).decode()
                payload = {"format": kind + "-zip", "text": text}
                (document,) = tool("import", **payload)["choices"]
                assert document["name"] == "exports/items.json"
                tool("import", **payload, selected=["invalid"], code=3)
                payload["selected"] = [document["id"]]
            else:
                payload = {"format": kind, "text": source.read_text(encoding="utf-8")}
            result = tool("import", **payload)
            (saved,) = result["workspace"]["requests"]
            assert saved["pathParameters"][0]["value"] == "lime /?#%"
            assert "/:item/:item" in saved["url"] and not result["drafts"]

    source = json.loads((root / "httpie.workspace ☕.json").read_bytes())
    group = source["entry"]["collections"][0]
    group["auth"] = {
        "type": "basic",
        "credentials": {"username": "reader", "password": "WEB_PRIVATE_PARENT"},
    }
    group["requests"][0]["auth"] = {"type": "inherited"}
    source["entry"]["icon"] = {"name": "globe", "color": "green"}
    env = source["entry"]["environments"][0]
    env["variables"].append({"name": "key", "value": "WEB_PRIVATE_KEY", "isSecret": True})
    draft = source["entry"]["drafts"][0]
    draft["auth"] = {
        "type": "bearer",
        "credentials": {"username": "", "password": "WEB_PRIVATE_TOKEN"},
    }
    draft["headers"].append({"name": "Cookie", "enabled": True, "value": "WEB_PRIVATE_COOKIE"})
    payload = {"format": "httpie", "text": json.dumps(source)}
    choices = tool("import", **payload)
    assert choices["workspaceName"] == source["entry"]["name"]
    assert choices["workspaceIcon"] == source["entry"]["icon"]
    items = tool("import", **payload, selected=[row["id"] for row in choices["choices"]])
    workspace = items["workspace"]
    (saved,) = workspace["requests"]
    (draft,) = items["drafts"]
    profile = items["authDefaults"][saved["collectionID"]]
    assert saved["inheritsCollectionAuth"] and profile["username"] == "reader"
    assert profile["auth"] == "Basic" and profile["credential"] == ""
    assert draft["auth"] == "Bearer token" and draft["credential"] == ""
    assert not draft["headers"][-1]["enabled"] and not draft["headers"][-1]["value"]
    assert workspace["environments"][0]["variables"][-1]["value"] == ""
    assert all("Keychain" not in warning for warning in items["warnings"])

    # Browser-created secrets must also be removed during export.
    draft["credential"] = "WEB_PRIVATE_EXPORT"
    workspace["environments"][0]["variables"][-1]["value"] = "WEB_PRIVATE_ENV"
    exported = {key: items[key] for key in ("workspace", "drafts", "authDefaults")}
    choices = tool("export", **exported)
    selected = [row["id"] for row in choices["choices"]]
    assert len(selected) == 3 and any(row["isPrivate"] for row in choices["choices"])
    text = tool("export", **exported, selected=selected)["text"]
    portable = json.loads(text)["entry"]
    assert portable["collections"][0]["auth"]["credentials"]["username"] == "reader"
    assert portable["collections"][0]["requests"][0]["auth"]["type"] == "inherited"
    assert len(portable["drafts"]) == 1
    again = tool("import", format="httpie", text=text, selected=["d/0"])
    assert not again["workspace"]["requests"] and len(again["drafts"]) == 1
    assert again["drafts"][0]["body"] == draft["body"]

    command = (
        "curl -u reader:WEB_PRIVATE_AUTH -F title=lime -F password=WEB_PRIVATE_FIELD "
        "-F picture=@/WEB_PRIVATE/path/file.png https://example.invalid/upload"
    )
    result = tool("import", format="command", text=command)
    assert not result["workspace"]["requests"]
    (draft,) = result["drafts"]
    assert draft["auth"] == "Basic" and draft["credential"] == ""
    ordinary, private, upload = draft["multipartParts"]
    assert ordinary["value"] == "lime" and not private["value"] and not private["enabled"]
    assert not upload["file"]["fileID"] and "/" not in upload["file"]["path"]
    assert not draft["inheritsCollectionAuth"]
    del upload["file"]
    upload["filename"] = "WEB_PRIVATE_NAME.png"
    for mode in ("Multipart", "Binary file"):
        draft["bodyMode"] = mode
        text = tool(
            "export", workspace=result["workspace"], drafts=[draft], selected=[draft["id"]]
        )["text"]
        assert "upload" in text
        converted = tool("import", format="httpie", text=text, selected=["d/0"])
        assert converted["drafts"][0]["bodyMode"] == mode
    tool("import", format="command", text="curl https://example.invalid/?token=WEB_PRIVATE", code=3)
    assert not server.received
    print("PASS browser conversion, selection, drafts, collection auth, privacy and ZIP paths")


def verify(cli, root, server):
    def run(*args, code=0):
        result = subprocess.run([cli, *args, "--json"], cwd=root, capture_output=True, timeout=20)
        assert result.returncode == code, (args[0], result.returncode, result.stderr)
        assert b"PRIVATE_" not in result.stdout + result.stderr
        if code == 2:
            assert b"HTTPie" in result.stderr and not result.stdout
        return json.loads(result.stdout) if result.stdout and args[0] != "init" else None

    for kind, document, expected, pointer, key in fixtures(server.server_port):
        server.received.clear()
        source = root / f"{kind} ☕.json"
        native = root / f"{kind} converted.json"
        content = json.dumps(document, indent=2, ensure_ascii=False).encode()
        source.write_bytes(content)
        audit = run("project-inspect", source)
        assert (audit["format"], audit["requests"]) == (kind, len(expected))
        assert not run("project-diff", source, source)["changed"]

        # Only the comparison candidate changes. It is never imported or sent.
        changed = json.loads(content)
        row = changed
        for token in pointer[1:].split("/"):
            row = row[int(token)] if isinstance(row, list) else row[token]
        row.get("request", row)[key] = "PRIVATE_change"
        other = root / "changed.json"
        other.write_text(json.dumps(changed), encoding="utf-8")
        diff = run("project-diff", source, other, code=4)
        (finding,) = diff["findings"]
        assert finding["before"]["pointer"] == pointer and finding["fields"] == [key]
        assert finding["before"]["line"] > 1 and finding["after"]["line"] == 1

        run("init", "--workspace", native)
        empty = native.read_bytes()
        command = [
            "collection-import",
            source,
            "--format",
            kind.split(".")[0],
            "--workspace",
            native,
        ]
        if kind == "httpie.workspace":
            # A regular Apply must keep drafts out of unattended saved runs.
            staged = root / "preserved.json"
            run("init", "--workspace", staged)
            keep = command[:-1] + [staged]
            summary = run(*keep)
            assert summary["requests"] == 1 and summary["drafts"] == 1
            checkpoint = root / "preserved.json.editor-session.json"
            assert not checkpoint.exists()
            assert run(*keep, "--apply") == summary
            assert len(json.loads(staged.read_bytes())["requests"]) == 1
            recovered = json.loads(checkpoint.read_bytes())
            assert len(recovered["drafts"]) == 1
            assert recovered["drafts"][0]["id"] in recovered["openTabs"]
            assert recovered["drafts"][0]["body"] == expected[1][4]
            metadata = root / "workspace-icon.json"
            identity = {
                "name": "PRIVATE_other",
                "icon": {"name": "globe", "color": "green"},
                "collections": [],
                "drafts": [],
                "environments": [],
            }
            metadata.write_text(
                json.dumps({"meta": document["meta"], "entry": identity}), encoding="utf-8"
            )
            run("collection-import", metadata, *keep[2:], "--space-metadata", "color", "--apply")
            updated = json.loads(staged.read_bytes())
            assert updated["name"] == document["entry"]["name"]
            assert updated["icon"] == {"name": "default", "color": "green"}
            assert json.loads(checkpoint.read_bytes())["drafts"] == recovered["drafts"]
            assert not server.received
            command.append("--save-drafts")
        preview = run(*command)
        assert preview["requests"] == len(expected) and preview["secretDescriptors"] == 0
        assert native.read_bytes() == empty
        assert run(*command, "--apply") == preview
        saved = native.read_bytes()
        assert run("project-inspect", native)["requests"] == len(expected)
        assert not server.received
        if kind in {"httpie.workspace", "httpie.environment"}:
            variable = json.loads(saved)["environments"][0]["variables"][0]
            assert variable["value"] == "PRIVATE_value"
        if kind in {"httpie.workspace", "httpie.collection"}:
            imported = json.loads(saved)["requests"][0]
            assert "/:item?" in imported["url"]
            assert imported["pathParameters"][0]["value"] == "lime tea"
        if expected:
            assert run("run", native, "--format", "native", "--deadline", "10")["passed"]
            assert server.received == expected, (kind, server.received)
        assert native.read_bytes() == saved and source.read_bytes() == content
        print(f"PASS {kind} inspection, drift, preview, import and {len(expected)} replay(s)")

    # Replay both plain and ZIP imports through the saved-request engine, including
    # repeated path rows and reserved characters that must stay in one segment.
    origin = f"http://127.0.0.1:{server.server_port}"
    address = origin + "/catalog/:item/:item?raw=%2B"
    parameter = "lime /?#%"
    postman = {
        "info": {
            "name": "PRIVATE_group",
            "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
        },
        "item": [
            {
                "name": "PRIVATE_path",
                "request": {
                    "method": "GET",
                    "url": {"raw": address, "variable": [{"key": "item", "value": parameter}]},
                },
            }
        ],
    }
    insomnia = {
        "__export_format": 4,
        "resources": [
            {"_id": "wrk_1", "_type": "workspace", "name": "PRIVATE_space"},
            {
                "_id": "req_1",
                "_type": "request",
                "name": "PRIVATE_path",
                "parentId": "wrk_1",
                "method": "GET",
                "url": address,
                "pathParameters": [{"name": "item", "value": parameter}],
            },
        ],
    }
    segment = "lime%20%2F%3F%23%25"
    for kind, document in (("postman", postman), ("insomnia", insomnia)):
        for extension in ("json", "zip"):
            source = root / f"{kind}-path.{extension}"
            native = root / f"{kind}-{extension}.converted.json"
            if extension == "zip":
                with zipfile.ZipFile(source, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                    archive.writestr("exports/items.json", json.dumps(document))
            else:
                source.write_text(json.dumps(document), encoding="utf-8")
            server.received.clear()
            run("init", "--workspace", native)
            command = ["collection-import", source, "--format", kind, "--workspace", native]
            preview = run(*command)
            assert preview["requests"] == 1 and run(*command, "--apply") == preview
            assert not server.received
            assert run("run", native, "--format", "native", "--deadline", "10")["passed"]
            assert server.received == [("GET", f"/catalog/{segment}/{segment}?raw=%2B", "", "", "")]
            print(f"PASS {kind} {extension} path replay")

    verify_browser_exchange(cli, root, server)
    server.received.clear()
    native = root / "rejection workspace.json"
    run("init", "--workspace", native)
    empty = native.read_bytes()
    initial = json.loads((root / "httpie.request ☕.json").read_bytes())
    rejected = root / "unsupported.json"
    for change in [
        {"tlsProfile": "PRIVATE_SETTING"},
        {"auth": {"type": "PRIVATE_PROFILE"}},
        {"body": {"type": "PRIVATE_MODE"}},
        {"method": "BAD METHOD"},
        # An enabled row without a corresponding /:name segment is invalid.
        {"pathParams": [{"name": "PRIVATE_UNBOUND", "value": "1", "enabled": True}]},
    ]:
        initial_entry = initial["entry"]
        document = {**initial, "entry": {**initial_entry, **change}}
        rejected.write_text(json.dumps(document), encoding="utf-8")
        run(
            "collection-import",
            rejected,
            "--format",
            "httpie",
            "--workspace",
            native,
            "--apply",
            code=2,
        )
        assert native.read_bytes() == empty
    # The common preview has a 100-warning budget. Repeated identical warnings
    # from an otherwise valid HAR must not make a larger capture unimportable.
    capture = json.loads((root / "har ☕.json").read_bytes())
    capture["log"]["entries"] *= 40
    batch = root / "larger.har"
    batch.write_text(json.dumps(capture), encoding="utf-8")
    result = run("collection-import", batch, "--format", "har", "--workspace", native)
    assert result["requests"] == 40
    assert native.read_bytes() == empty and not server.received
    print("PASS five rejected HTTPie imports and 40-entry read-only HAR preview")

    for method in ("GET", "HEAD"):
        for mode, value in [("omitted", None), ("empty", ""), ("payload", "PRIVATE_☕")]:
            body = (
                {"type": "none"}
                if value is None
                else {"type": "text", "text": {"value": value, "format": "text/plain"}}
            )
            entry = {**initial["entry"], "method": method, "body": body}
            source = root / f"{method}-{mode}.httpie.json"
            source.write_text(json.dumps({**initial, "entry": entry}), encoding="utf-8")
            native = root / f"{method}-{mode}.json"
            run("init", "--workspace", native)
            run("collection-import", source, "--format", "httpie", "--workspace", native, "--apply")
            saved = native.read_bytes()
            draft = json.loads(saved)["requests"][0]
            assert draft["bodyMode"] == ("None" if value is None else "Raw text")
            server.received.clear()
            assert run("run", native, "--format", "native", "--deadline", "10")["passed"]
            assert server.received == [
                (method, "/catalog", "second", "" if value is None else "text/plain", value or "")
            ]
            assert native.read_bytes() == saved
        print(f"PASS {method} omitted, empty and nonempty HTTPie payloads through saved runs")


def verify_bodies(cli, httpie, root, server):
    environment = {
        "HOME": str(root),
        "HTTPIE_CONFIG_DIR": str(root),
        "NO_PROXY": "127.0.0.1,localhost",
        "PATH": os.defpath,
        "LANG": "en_US.UTF-8",
    }

    def run(args, code=0):
        result = subprocess.run(args, env=environment, cwd=root, capture_output=True, timeout=15)
        assert result.returncode == code, (args[0], result.returncode, result.stderr)
        return result.stdout

    assert run([httpie, "--version"]).strip() == b"3.2.4"
    payload = root / "synthetic upload.bin"
    payload.write_bytes(b"\x00\xff\x01binary")
    target = f"http://127.0.0.1:{server.server_port}/payload"
    native = [cli, "request", "POST", target]
    reference = [httpie, "--ignore-stdin", "--pretty=none", "--check-status"]
    for kind, options, flags, fields in [
        (
            "xml",
            ["--data", "<r>☕</r>", "--header", "Content-Type: application/xml"],
            ["--raw=<r>☕</r>"],
            ["Content-Type:application/xml"],
        ),
        (
            "yaml",
            ["--data", "count: 1", "--header", "Content-Type: text/yaml"],
            ["--raw=count: 1"],
            ["Content-Type:text/yaml"],
        ),
        (
            "json",
            ["--json-field", "items[0][id]:=5", "--json-field", "flag:=true"],
            [],
            ["items[0][id]:=5", "flag:=true"],
        ),
        ("form", ["--form", "tag=a +", "--form", "tag=two"], ["--form"], ["tag=a +", "tag=two"]),
        (
            "multipart",
            ["--multipart", "--form", "field=first", "--form", "other=second"],
            ["--multipart"],
            ["field=first", "other=second"],
        ),
        (
            "file part",
            ["--form", "name=example", "--form", "data@" + payload.name],
            ["--form"],
            ["name=example", "data@" + payload.name],
        ),
        ("binary", ["--binary-file", payload.name], [], ["@" + payload.name]),
    ]:
        server.received.clear()
        run(native + options)
        run(reference + flags + ["POST", target, *fields])
        actual, expected = server.received
        if kind == "form":
            # HTTPie declares its UTF-8 charset. Rill sends UTF-8 form bytes with
            # the bare media type, matching the Newman reference above.
            assert actual[:3] == expected[:3]
            assert actual[3] == "application/x-www-form-urlencoded"
            assert expected[3] == actual[3] + "; charset=utf-8"
        else:
            assert actual[:4] == expected[:4], (kind, actual[:4], expected[:4])
        if kind == "json":
            assert json.loads(actual[4]) == json.loads(expected[4])
        else:
            assert actual[4] == expected[4], (kind, actual[4], expected[4])
        print(f"PASS HTTPie Terminal 3.2.4 {kind}")
    server.received.clear()
    for args in [
        [cli, "request", "GET", target, "--data", "PRIVATE_BODY", "--binary-file", payload.name],
        [*native, "--data", "PRIVATE_BODY", "--form", "field=yes"],
        [*native, "--multipart"],
        [*native, "--binary-file", payload.name, "--offline"],
    ]:
        run(args, code=2)
    assert not server.received
    print("PASS invalid and conflicting body options rejected before traffic")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument(
        "--httpie", type=Path, help="also compare live HTTPie Terminal 3.2.4 bodies"
    )
    args = parser.parse_args()
    cli = args.cli.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="rill migrations ") as directory:
        with HTTPServer(("127.0.0.1", 0), Capture) as server:
            server.received = []
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                verify(cli, Path(directory), server)
                if args.httpie:
                    verify_bodies(cli, args.httpie.resolve(strict=True), Path(directory), server)
            finally:
                server.shutdown()
                thread.join()


if __name__ == "__main__":
    main()
