"""Check review, loopback replay, contract reports and drift using a disposable workspace."""

import argparse
import json
import select
import subprocess
import tempfile
from contextlib import contextmanager
from pathlib import Path


def definition(base, value):
    return {
        "openapi": "3.1.1",
        "info": {"title": "Tally", "version": "1.0"},
        "servers": [{"url": base}],
        "paths": {
            "/tally": {
                "get": {
                    "summary": f"Tally {value}",
                    "responses": {
                        "200": {
                            "description": "OK",
                            "content": {
                                "application/json": {
                                    "schema": {
                                        "type": "object",
                                        "properties": {"count": {"type": "integer"}},
                                        "required": ["count"],
                                    },
                                    "example": {"count": value},
                                }
                            },
                        }
                    },
                }
            }
        },
    }


@contextmanager
def replay(cli, folder, project):
    with subprocess.Popen(
        [cli, "mock-serve", "--project", project, "--port", "0", "--json", "--control-stdin"],
        cwd=folder,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    ) as server:
        try:
            assert select.select([server.stdout], [], [], 15)[0], "mock readiness timeout"
            ready = json.loads(server.stdout.readline())
            base = ready["baseURL"].rstrip("/")
            assert ready["state"] == "ready" and base.startswith("http://127.0.0.1:")
            yield base
        finally:
            try:
                server.communicate(b"stop\n", timeout=10)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait()
                raise
        assert server.returncode == 0


def verify(cli, folder):
    def run(*args, code=0):
        result = subprocess.run([cli, *args], cwd=folder, capture_output=True, timeout=20)
        assert result.returncode == code, (args[0], result.returncode, result.stderr)
        return result.stdout

    def write(name, data):
        (folder / name).write_text(json.dumps(data), encoding="utf-8")

    original = ["--workspace", "saved.json"]
    placeholder = "http://127.0.0.1:1"
    write("old.json", definition(placeholder, 0))
    run("init", *original)
    run("openapi-import", "old.json", "--apply", *original)
    source = json.loads(run("openapi-list", *original, "--json"))[0]["id"]
    saved = (folder / "saved.json").read_bytes()
    review = ["openapi-review", source, *original, "--source", "candidate.json"]
    for value in (1, 2):
        project = f"mock-{value}.json"
        examples = f"examples-{value}.json"
        write("candidate.json", definition(placeholder, value))
        run(*review, "--format", "mock", "--output", project)
        with replay(cli, folder, project) as base:
            write("candidate.json", definition(base, value))
            run(*review, "--format", "examples", "--output", examples)
            disabled = json.loads((folder / examples).read_bytes())
            draft = disabled["requests"][0]
            draft["apiLink"]["checkContract"] = False
            write("disabled.json", disabled)
            run("contract-check", draft["id"], "--workspace", "disabled.json", code=2)
            report = f"report-{value}.html"
            result = run(
                "contract-run",
                source,
                "--workspace",
                examples,
                "--report",
                report,
                "--report-format",
                "html",
                "--comparison-output",
                f"run-{value}.json",
                "--json",
            )
            assert json.loads(result)["passed"]
            html = (folder / report).read_text()
            assert base not in html and source in html and "rill contract-run" in html
            run("request", base + "/tally", "--save-test", f"test-{value}.json")
            run("run", f"test-{value}.json", "--format", "native")
    assert (folder / "saved.json").read_bytes() == saved
    run("report-diff", "run-1.json", "run-2.json", "--raw-html-diff", "changes.html", code=4)
    assert "/count" in (folder / "changes.html").read_text()

    entry = {
        "request": {"url": placeholder + "/PRIVATE", "method": "GET"},
        "response": {"status": 200, "content": {"text": json.dumps({"PRIVATE": "PRIVATE"})}},
    }
    write("private.har", {"log": {"version": "1.2", "entries": [entry]}})
    run("mock-generate", "private.har", "--from-har", "--output", "sanitized.json")
    assert "PRIVATE" not in (folder / "sanitized.json").read_text()
    with replay(cli, folder, "sanitized.json") as base:
        result = run("request", base + "/recordings/1", "--body-stdout")
        assert json.loads(result) == {"field1": "[REDACTED]"}
    print(
        "PASS selective review, mock replay, saved test, contract reports, JSON drift and sanitized HAR"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    cli = parser.parse_args().cli.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="Rill review ") as folder:
        verify(cli, Path(folder))


if __name__ == "__main__":
    main()
