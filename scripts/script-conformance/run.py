#!/usr/bin/env python3
"""Compare independently authored synthetic workflows against recorded Newman results, loopback only."""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent


def event(source: str, phase: str = "test") -> dict:
    return {"listen": phase, "script": {"type": "text/javascript", "exec": [source]}}


def test(status: int = 200) -> str:
    return f"pm.test('synthetic status', () => {{ pm.response.to.have.status({status}); }});"


def item(name: str, url: str, scripts: list | None = None, headers: dict | None = None) -> dict:
    return {
        "name": name,
        "request": {
            "method": "GET",
            "url": url,
            "header": [{"key": key, "value": value} for key, value in (headers or {}).items()],
        },
        "event": scripts if scripts is not None else [event(test())],
    }


def collection(items: list, scripts: list | None = None) -> dict:
    return {
        "info": {
            "name": "Rill synthetic conformance",
            "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
        },
        "variable": [{"key": "fallback", "value": "collection-fallback"}],
        "item": items,
        "event": scripts or [],
    }


class Fixture(BaseHTTPRequestHandler):
    records: list[dict] = []

    def do_GET(self) -> None:
        selected = {
            key.lower(): value
            for key, value in self.headers.items()
            if key.lower().startswith("x-case-")
        }
        self.records.append({"path": self.path, "headers": selected})
        body = json.dumps({"token": "synthetic-token", "seen": selected}).encode()
        self.send_response(404 if self.path == "/expected404" else 200)
        self.send_header("Content-Type", "application/json")
        self.send_header("X-Token", "synthetic-header")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_args: object) -> None:
        pass


def corpus(base: str) -> list[tuple[str, dict, dict, bool, list[str]]]:
    inherited = collection(
        [
            {
                "name": "Folder",
                "event": [
                    event("pm.environment.set('order', 'folder');", "prerequest"),
                    event("pm.environment.set('post', 'folder');"),
                ],
                "item": [
                    item(
                        "Login",
                        base + "/login",
                        [
                            event("pm.environment.set('order', 'request');", "prerequest"),
                            event(
                                "pm.environment.set('post', 'request'); pm.environment.set('token', pm.response.json().token); pm.environment.set('header', pm.response.headers.get('X-Token')); "
                                + test()
                            ),
                        ],
                        {"X-Case-Order": "{{order}}"},
                    ),
                    item(
                        "Echo",
                        base + "/echo",
                        headers={
                            "X-Case-Order": "{{order}}",
                            "X-Case-Post": "{{post}}",
                            "X-Case-Token": "{{token}}",
                            "X-Case-Header": "{{header}}",
                        },
                    ),
                ],
            },
        ],
        [
            event("pm.environment.set('order', 'collection');", "prerequest"),
            event("pm.environment.set('post', 'collection');"),
        ],
    )
    branching = collection(
        [
            {
                "name": "A",
                "item": [
                    item(
                        "Skip",
                        base + "/never-skip",
                        [event("pm.execution.skipRequest();", "prerequest")],
                    ),
                    item(
                        "Branch",
                        base + "/branch",
                        [event(test() + " pm.execution.setNextRequest('Target');")],
                    ),
                ],
            },
            item("Not visited", base + "/never-branch"),
            {
                "name": "B",
                "item": [
                    item(
                        "Target",
                        base + "/target",
                        [event(test() + " pm.execution.setNextRequest(null);")],
                    )
                ],
            },
            item("After stop", base + "/never-stop"),
        ]
    )
    failure = collection(
        [
            item(
                "Failure",
                base + "/failed-check",
                [event(test(500) + " pm.environment.set('after', 'retained');")],
            ),
            item("After", base + "/after-failed-check", headers={"X-Case-After": "{{after}}"}),
        ]
    )
    conditional = collection(
        [
            item(
                "Conditional",
                base + "/conditional",
                [
                    event(
                        "if (pm.environment.get('run') === 'yes') { pm.environment.set('choice', 'yes'); } else { pm.execution.skipRequest(); }",
                        "prerequest",
                    ),
                    event(test()),
                ],
            ),
            item(
                "Echo",
                base + "/echo-choice",
                headers={"X-Case-Choice": "{{choice}}", "X-Case-Fallback": "{{fallback}}"},
            ),
        ]
    )
    scopes = collection(
        [
            item(
                "Scopes",
                base + "/scopes",
                [
                    event(
                        "pm.globals.set('g', 'global'); pm.collectionVariables.set('c', 'collection'); pm.environment.set('copy', pm.globals.get('g')); pm.variables.set('local', 'local'); pm.environment.unset('removed');",
                        "prerequest",
                    ),
                    event(test()),
                ],
                {
                    "X-Case-G": "{{g}}",
                    "X-Case-C": "{{c}}",
                    "X-Case-Copy": "{{copy}}",
                    "X-Case-Local": "{{local}}",
                },
            ),
        ]
    )
    return [
        (
            "bracket-header-and-alias",
            collection(
                [
                    item(
                        "Read token",
                        base + "/read-header",
                        [
                            event(
                                "const reply = pm.response.json(); pm.environment.set('seen', reply['seen']['x-case-value']); pm.test('payload', function () { pm.response.to.have.header('X-Token'); pm.expect(reply.token).to.eql('synthetic-token'); });"
                            )
                        ],
                        {"X-Case-Value": "field"},
                    ),
                    item("Write", base + "/write-header", headers={"X-Case-Echo": "{{seen}}"}),
                ]
            ),
            {},
            True,
            ["seen"],
        ),
        (
            "nested-truthy",
            collection(
                [
                    item(
                        "Choose",
                        base + "/truth",
                        [
                            event(
                                "if (!pm.environment.get('missing')) { if (pm.variables.get('sw') !== 'yes') { pm.environment.set('branch', 'inner'); } else { pm.environment.set('branch', 'else'); } }",
                                "prerequest",
                            ),
                            event(test()),
                        ],
                        {"X-Case-Branch": "{{branch}}"},
                    )
                ]
            ),
            {"sw": "no"},
            True,
            ["branch"],
        ),
        (
            "failed-callback-continues",
            collection(
                [
                    item(
                        "Multiple",
                        base + "/multi",
                        [
                            event(
                                "pm.test('fail', function () { pm.expect(pm.response.json().token).to.equal('wrong'); pm.response.to.have.status(404); }); "
                                + test()
                                + " pm.environment.set('continued', 'true');"
                            )
                        ],
                    )
                ]
            ),
            {},
            False,
            ["continued"],
        ),
        (
            "nested-inherited-header",
            collection(
                [
                    {
                        "name": "Outer",
                        "event": [event("pm.environment.set('part', 'outer');", "prerequest")],
                        "item": [
                            {
                                "name": "Inner",
                                "event": [
                                    event(
                                        "pm.request.headers.upsert({value:pm.environment.get('part') + '-inner',key:'X-Case-Scope'});",
                                        "prerequest",
                                    )
                                ],
                                "item": [item("First", base + "/nested")],
                            }
                        ],
                    }
                ],
                [event("pm.environment.set('part', 'root');", "prerequest")],
            ),
            {},
            True,
            ["part"],
        ),
        (
            "final-branch-wins",
            collection(
                [
                    item(
                        "Dispatch",
                        base + "/dispatch",
                        [
                            event(
                                test()
                                + " pm.execution.setNextRequest(null); pm.execution.setNextRequest('Finish');"
                            )
                        ],
                    ),
                    item("Unused", base + "/never"),
                    item("Finish", base + "/finish"),
                ]
            ),
            {},
            True,
            [],
        ),
        (
            "scoped-read-empty",
            collection(
                [
                    item(
                        "Empty",
                        base + "/empty",
                        [
                            event(
                                "pm.environment.set('fallback', ''); pm.environment.set('copy', pm.collectionVariables.get('fallback'));",
                                "prerequest",
                            ),
                            event(
                                "pm.test('empty override', () => { pm.expect(pm.environment.get('fallback')).to.equal(''); });"
                            ),
                        ],
                        {"X-Case-Value": "x{{fallback}}y", "X-Case-Copy": "{{copy}}"},
                    )
                ]
            ),
            {},
            True,
            ["copy", "fallback"],
        ),
        (
            "header-mutations",
            collection(
                [
                    item(
                        "Update",
                        base + "/headers",
                        [
                            event(
                                "pm.request.headers.remove('X-Case-Drop'); pm.request.headers.upsert({key:'X-Case-Keep',value:'prefix-' + pm.environment.get('suffix')}); pm.request.headers.add({key:'X-Case-Add',value:'new'});",
                                "prerequest",
                            ),
                            event(test()),
                        ],
                        {"X-Case-Drop": "old", "X-Case-Keep": "old"},
                    ),
                    item("Independent", base + "/unchanged"),
                ]
            ),
            {"suffix": "second"},
            True,
            ["suffix"],
        ),
        (
            "response-alias",
            collection(
                [
                    item(
                        "Read",
                        base + "/read",
                        [
                            event(
                                "const data = pm.response.json(); pm.environment.set('saved', data.token); "
                                + test()
                            )
                        ],
                    ),
                    item("Use", base + "/use", headers={"X-Case-Token": "{{saved}}"}),
                ]
            ),
            {},
            True,
            ["saved"],
        ),
        (
            "phase-unset",
            collection(
                [
                    item(
                        "Seed",
                        base + "/seed",
                        [event("pm.environment.set('fallback', 'override'); " + test())],
                    ),
                    item(
                        "Restore",
                        base + "/restore",
                        [event("pm.environment.unset('fallback');", "prerequest"), event(test())],
                        {"X-Case-Value": "{{fallback}}"},
                    ),
                ]
            ),
            {},
            True,
            ["fallback"],
        ),
        ("inheritance-extraction", inherited, {}, True, ["token", "header", "post", "order"]),
        ("skip-branch-stop", branching, {}, True, []),
        ("failed-check-mutation", failure, {}, False, ["after"]),
        ("conditional-yes", conditional, {"run": "yes", "choice": "initial"}, True, ["choice"]),
        ("conditional-skip", conditional, {"run": "no", "choice": "initial"}, True, ["choice"]),
        ("scoped-mutation", scopes, {"removed": "old"}, True, ["copy", "removed"]),
        (
            "expected-non2xx",
            collection([item("Expected404", base + "/expected404", [event(test(404))])]),
            {},
            True,
            [],
        ),
    ]


def values(path: Path) -> dict:
    return {
        row["key"]: row.get("value")
        for row in json.loads(path.read_text())["values"]
        if row.get("enabled", True)
    }


def inventory(cli, collection_file, env, *, translate, valid):
    result = subprocess.run(
        [
            cli,
            "preflight",
            collection_file,
            "--environment-file",
            env,
            "--script-inventory",
            "--json",
            *(["--translate-scripts"] if translate else []),
        ],
        capture_output=True,
        timeout=15,
    )
    assert result.returncode == (0 if valid else 2), result.stderr
    assert b"PRIVATE" not in result.stdout + result.stderr
    report = json.loads(result.stdout)
    assert not report["sendsRequests"] and report["passed"] == valid
    return report["checks"]["scriptInventory"]["sources"]


def verify_statements(cli, source, env, reference):
    for translate in (False, True):
        sources = inventory(cli, source, env, translate=translate, valid=translate)
        positions = []
        for block in sources:
            for construct in block["constructs"]:
                assert construct["classification"] == ("translated" if translate else "recognized")
                positions.append(
                    f"{block['location']} {construct['line']}:{construct['byteColumn']} {construct['code']}"
                )
        assert positions == reference["statements"], (positions, reference["statements"])


def verify_blockers(cli, source, env, base):
    # Grammar recognition can survive a rejected plan, but translation cannot.
    first = "pm.environment.unset('PRIVATE');"
    prefix = "/* π */  "
    for unsupported in [
        "pm.sendRequest('PRIVATE');",
        "pm.variables.clear();",
        "pm.iterationData.set('PRIVATE', 'value');",
        "pm.vault.get('PRIVATE');",
        "require('PRIVATE');",
        "pm.test.skip('PRIVATE', function(){});",
        "pm.request.body.update('PRIVATE');",
        "pm.environment.clear();",
        "pm.PRIVATE();",
        "@",
        "`PRIVATE`",
    ]:
        source.write_text(
            json.dumps(
                collection(
                    [
                        item("First", base + "/first"),
                        item(
                            "Later", base + "/later", [event(first + "\r\n" + prefix + unsupported)]
                        ),
                    ]
                )
            )
        )
        blocks = inventory(cli, source, env, translate=True, valid=False)
        assert blocks[0]["constructs"][0]["classification"] == "recognized"
        assert blocks[1]["location"] == "/item/1/event/0"
        assert blocks[1]["constructs"] == [
            {
                "classification": "recognized",
                "code": "pm.environment.unset",
                "line": 1,
                "byteColumn": 1,
            },
            {
                "classification": "unsupported",
                "code": "script.unsupportedSyntax",
                "line": 2,
                "byteColumn": 1 + len(prefix.encode()),
            },
        ], (unsupported, blocks[1])
    print("PASS 11 unsupported constructs with exact CRLF and UTF-8 byte positions")


def run(cli: Path) -> None:
    baseline = json.loads((HERE / "reference.json").read_text())
    cases = baseline["cases"]
    server = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    base = f"http://127.0.0.1:{server.server_port}"
    try:
        with tempfile.TemporaryDirectory(prefix="rill-newman conformance ") as directory:
            root = Path(directory)
            scenarios = corpus(base)
            if set(cases) != {scenario[0] for scenario in scenarios}:
                raise AssertionError("Synthetic corpus and recorded reference cases differ.")
            for name, source, environment, passed, exported in scenarios:
                reference = cases[name]
                normalized = json.dumps([source, environment, passed, exported], sort_keys=True)
                digest = hashlib.sha256(
                    normalized.replace(base, "http://127.0.0.1:0").encode()
                ).hexdigest()
                if digest != reference["inputSHA256"]:
                    raise AssertionError(f"{name}: input changed since the reference capture.")
                collection_file, env = root / "collection.json", root / "env.json"
                collection_file.write_text(json.dumps(source))
                env.write_text(
                    json.dumps(
                        {
                            "name": "Synthetic",
                            "_postman_variable_scope": "environment",
                            "values": [
                                {"key": key, "value": value, "enabled": True}
                                for key, value in environment.items()
                            ],
                        }
                    )
                )
                Fixture.records.clear()
                verify_statements(cli, collection_file, env, reference)
                assert not Fixture.records, "Offline inspection sent traffic"
                expected_wire = reference["wire"]
                rill_report, rill_env = root / "rill.json", root / "rill-env.json"
                Fixture.records.clear()
                candidate = subprocess.run(
                    [
                        str(cli),
                        "run",
                        str(collection_file),
                        "--environment-file",
                        str(env),
                        "--translate-scripts",
                        "--continue-on-failure",
                        "--report",
                        str(rill_report),
                        "--export-scope",
                        "environment",
                        "--export-environment",
                        str(rill_env),
                        "--overwrite",
                        "--json",
                    ],
                    capture_output=True,
                    timeout=60,
                )
                actual_wire = list(Fixture.records)
                if reference["exit"] != (0 if passed else 1) or candidate.returncode != (
                    0 if passed else 4
                ):
                    raise AssertionError(
                        f"{name}: exits Newman={reference['exit']}, Rill={candidate.returncode}; Rill diagnostics={candidate.stderr.decode()}"
                    )
                if actual_wire != expected_wire:
                    raise AssertionError(
                        f"{name}: synthetic wire mismatch\nNewman={expected_wire}\nRill={actual_wire}"
                    )
                r = json.loads(rill_report.read_text())
                checks = sum(item.get("checkCount", len(item["checks"])) for item in r["outcomes"])
                failed = sum(
                    item.get("failedCheckCount", sum(not c["passed"] for c in item["checks"]))
                    for item in r["outcomes"]
                )
                if (checks, failed) != (reference["checks"], reference["failed"]):
                    raise AssertionError(
                        f"{name}: assertion counts differ {(checks, failed)} != {(reference['checks'], reference['failed'])}"
                    )
                reference_values, candidate_values = reference["environment"], values(rill_env)
                for key in exported:
                    if reference_values.get(key) != candidate_values.get(key):
                        raise AssertionError(
                            f"{name}: synthetic environment mutation differs for {key}"
                        )
                print(
                    f"PASS {name}: {len(actual_wire)} HTTP requests, {checks} checks, {failed} failures"
                )
            Fixture.records.clear()
            verify_blockers(cli, collection_file, env, base)
            assert not Fixture.records
            # Unknown and remote source must fail before even the first request.
            for source in [
                event("unknownPrivateCall('private-source');"),
                {"listen": "test", "script": {"src": base + "/never-fetch-script"}},
            ]:
                collection_file.write_text(
                    json.dumps(
                        collection(
                            [
                                item("First", base + "/never-first"),
                                item("Later", base + "/never-later", [source]),
                            ]
                        )
                    )
                )
                Fixture.records.clear()
                blocked = subprocess.run(
                    [str(cli), "run", str(collection_file), "--translate-scripts", "--json"],
                    capture_output=True,
                    timeout=30,
                )
                if (
                    blocked.returncode != 2
                    or Fixture.records
                    or b"private-source" in blocked.stderr + blocked.stdout
                ):
                    raise AssertionError(
                        "Unsupported source did not fail closed with redacted diagnostics."
                    )
            print(f"PASS fail-closed source cases and recorded Newman {baseline['newman']} corpus")
    finally:
        server.shutdown()
        server.server_close()
        worker.join(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    run(parser.parse_args().cli.resolve(strict=True))
