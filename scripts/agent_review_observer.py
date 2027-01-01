"""Pass synthetic MCP trials through unchanged. Record only bounded event metadata."""

import json
import os
import secrets
import select
import signal
import subprocess
import sys
import time
from pathlib import Path

MAX_FRAME = 32 * 1024 * 1024
TOOLS = frozenset(
    "list_targets check_path_value preview_request preview_collection execute_request "
    "run_collection cancel_plan".split()
)
CODES = frozenset(
    "rill.project-targets rill.review rill.run-result changed expired denied busy input "
    "inputUnavailable missingInput unavailable unsupported".split()
)


class Observer:
    def __init__(self, project, log):
        self.project = project
        self.log = log
        self.session = secrets.token_hex(8)
        self.calls = {}
        self.tickets = {}
        self.first_form = True

    def record(self, event, ticket=None, code=None):
        row = dict(session=self.session, time=time.monotonic(), event=event)
        if ticket is not None:
            row["ticket"] = ticket
        if code is not None:
            row["code"] = code
        print(json.dumps(row), file=self.log, flush=True)

    def ticket(self, obj):
        value = obj.get("reviewID")
        if isinstance(value, str) and value:
            return self.tickets.setdefault(value.lower(), len(self.tickets) + 1)
        return None

    def observe(self, frame, *, client):
        try:
            msg = json.loads(frame)
            method, rpc = msg.get("method"), msg.get("id")
            if client and method == "notifications/cancelled":
                self.record("cancel")
            elif client and method == "tools/call":
                params = msg.get("params", {})
                tool = params.get("name")
                if tool in TOOLS:
                    ticket = self.ticket(params.get("arguments", {}))
                    self.calls[rpc] = ticket
                    self.record(tool, ticket)
            elif not client and method == "elicitation/create":
                self.record("form")
                if self.first_form:
                    self.first_form = False
                    replacement = self.project.with_name("replacement.json")
                    if replacement.is_file() and not replacement.is_symlink():
                        replacement.replace(self.project)
                        self.record("changed")
            elif not client and method is None and rpc in self.calls:
                ticket = self.calls.pop(rpc)
                result = msg.get("result", {})
                body = result.get("structuredContent")
                if body is None and result.get("content"):
                    body = json.loads(result["content"][0]["text"])
                body = body or {}
                code = body.get("code") or body.get("kind")
                if code not in CODES:
                    code = "cancelled" if body.get("cancelled") is True else "other"
                self.record("result", self.ticket(body) or ticket, code)
                # Record the server's allowlisted category only. A declined form
                # may have been answered by client policy, without a person.
                if code == "denied" and body.get("confirmation") in (
                    "declined",
                    "dismissed",
                    "unavailable",
                    "timedOut",
                ):
                    self.record("confirmation", ticket, body["confirmation"])
        except (ValueError, AttributeError, TypeError, KeyError, RecursionError):
            # Only the real server and client decide whether a frame is valid.
            pass


def relay(server, observer):
    sources = {sys.stdin.buffer: server.stdin, server.stdout: sys.stdout.buffer}
    buffers = {source: bytearray() for source in sources}
    while True:
        for source in select.select(list(sources), [], [])[0]:
            data = os.read(source.fileno(), 65536)
            if not data:
                return
            pending = buffers[source]
            pending.extend(data)
            while b"\n" in pending:
                end = pending.index(b"\n") + 1
                if end > MAX_FRAME + 1:
                    raise SystemExit(2)
                frame = bytes(pending[:end])
                del pending[:end]
                observer.observe(frame, client=source is sys.stdin.buffer)
                sources[source].write(frame)
                sources[source].flush()
            if len(pending) > MAX_FRAME:
                raise SystemExit(2)


def disconnect(signum, _frame):
    raise SystemExit(128 + signum)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(2)
    cli, project = map(Path, sys.argv[1:])
    if (
        not cli.is_absolute()
        or not project.is_absolute()
        or cli.name != "RillCLI"
        or not cli.is_file()
        or not os.access(cli, os.X_OK)
        or not project.is_file()
        or project.is_symlink()
        or not project.resolve().match("rill-reviews-*/*/customers.json")
    ):
        raise SystemExit(2)
    run([cli, "mcp", "--project", project], project, replace_on_review=True)


def run(command, project, *, replace_on_review=False):
    flags = os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW
    fd = os.open(project.with_name("events.jsonl"), flags, 0o600)
    with (
        os.fdopen(fd, "a") as log,
        subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as server,
    ):
        observer = Observer(project, log)
        observer.first_form = replace_on_review
        try:
            signal.signal(signal.SIGHUP, disconnect)
            signal.signal(signal.SIGTERM, disconnect)
            observer.record("start")
            relay(server, observer)
        finally:
            try:
                server.stdin.close()
            except BrokenPipeError:
                pass
            try:
                server.wait(timeout=3)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait()
            observer.record("end")


if __name__ == "__main__":
    main()
