#!/usr/bin/env python3
"""Check an installed Rill gRPC client against the kit's independent Python HTTP/2 server."""

import argparse
import base64
import hashlib
import json
import os
import platform
import signal
import subprocess
import tempfile
import threading
import time
from itertools import islice
from pathlib import Path

# Each child immediately execs an independent binary. Never share the parent's
# Python gRPC runtime with it or run that runtime's fork handlers mid-RPC.
os.environ["GRPC_ENABLE_FORK_SUPPORT"] = "0"
from grpc_server import grpc, running

HERE = Path(__file__).resolve().parent
METHODS = {"Unary": 1, "ServerStream": 3, "ClientStream": 1, "Bidi": 1}
BINARY = b"\x00\x80\xffPRIVATE"
B64 = base64.b64encode(BINARY).decode("ascii")
MESSAGE = {"text": "PRIVATE echo ☕", "count": 42}
# Reference protobuf wire bytes for string field 1 followed by int32 field 2.
TEXT = MESSAGE["text"].encode("utf-8")
WIRE = b"\x0a" + bytes([len(TEXT)]) + TEXT + b"\x10\x2a"


class Observation:
    def __init__(self, scenario):
        self.scenario = scenario
        self.methods = []
        self.messages = []
        self.metadata = {}
        self.deadline = None
        self.started = threading.Event()
        self.ended = threading.Event()


class Observer(grpc.ServerInterceptor):
    """Capture what crosses the transport, including reflection calls with no handler."""

    def intercept_service(self, continuation, details):
        call = self.current
        call.methods.append(details.method)
        handler = continuation(details)
        if handler is None:
            return None
        request = "stream" if handler.request_streaming else "unary"
        response = "stream" if handler.response_streaming else "unary"
        mode = f"{request}_{response}"
        echo = getattr(handler, mode)

        def observed(payload, context):
            context.add_callback(call.ended.set)
            call.metadata = dict(context.invocation_metadata())
            call.deadline = context.time_remaining()
            context.send_initial_metadata(
                (("x-initial", "accepted"), ("authorization", "PRIVATE_AUTH"))
            )
            context.set_trailing_metadata(
                (("x-final", "complete"), ("set-cookie", "PRIVATE_COOKIE"))
            )
            # Reading a second element proves that the CLI half-closed its stream.
            call.messages = list(islice(payload, 2)) if handler.request_streaming else [payload]
            call.started.set()
            if call.scenario in ("cancel", "deadline"):
                call.ended.wait(8)
                context.abort(grpc.StatusCode.CANCELLED, "PRIVATE_STALL")
            if call.scenario == "denied":
                context.abort(grpc.StatusCode.PERMISSION_DENIED, "PRIVATE_DENIED")
            return echo(iter(call.messages) if handler.request_streaming else payload, context)

        return getattr(grpc, mode + "_rpc_method_handler")(observed)


def check(condition, failure):
    if not condition:
        raise RuntimeError(failure)


def verify(binary, root, port, observer):
    resources = binary.parent.parent / "Resources"
    compiler = resources / "protoc"
    env = {
        "HOME": str(root),
        "TMPDIR": str(root),
        "LANG": "en_US.UTF-8",
        "PATH": os.defpath,
        "NO_PROXY": "127.0.0.1",
    }
    workspace = root / "empty workspace.json"
    workspace.write_text(
        '{"version":1,"collections":[],"requests":[],"environments":[],"history":[]}',
        encoding="utf-8",
    )
    proto = root / "echo.proto"
    proto.write_bytes((HERE / "materials/echo.proto").read_bytes())
    imported = root / "client" / "service.proto"
    imported.parent.mkdir()
    imported.write_text(
        'syntax = "proto3"; package rill.kit; import "echo.proto"; '
        'import "google/protobuf/timestamp.proto"; '
        "message Event { EchoMessage echo = 1; google.protobuf.Timestamp time = 2; }",
        encoding="utf-8",
    )
    descriptor = root / "echo service.desc"
    subprocess.run(
        [
            compiler,
            f"--proto_path={root}",
            "--include_imports",
            f"--descriptor_set_out={descriptor}",
            proto,
        ],
        env=env,
        cwd=root,
        timeout=15,
        check=True,
    )
    message = root / "message.json"
    message.write_text(json.dumps(MESSAGE), encoding="utf-8")
    inputs = {file: file.read_bytes() for file in (workspace, proto, imported, descriptor, message)}
    common = [
        binary,
        "grpc",
        "--workspace",
        workspace,
        "--endpoint",
        f"grpc://127.0.0.1:{port}",
        "--data-file",
        message,
        "--json",
        "--metadata",
        "x-review:PRIVATE_ID",
        "--metadata",
        f"x-check-bin:{B64}",
    ]

    def invoke(mode, schema, scenario="echo", expected=0, extra=()):
        source = schema[0] if schema else "reflection"
        label = f"{mode} {scenario} {source}"
        call = Observation(scenario)
        observer.current = call
        timeout = 1 if scenario == "deadline" else 10
        args = [
            *common,
            "--method",
            "rill.kit.Echo/" + mode,
            "--timeout",
            str(timeout),
            *schema,
            *extra,
        ]
        start = time.monotonic()
        with subprocess.Popen(
            args, cwd=root, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE
        ) as process:
            try:
                if scenario == "cancel":
                    check(call.started.wait(5), label + " did not reach the server")
                    process.send_signal(signal.SIGINT)
                stdout, stderr = process.communicate(
                    timeout=6 if scenario in ("cancel", "deadline") else 15
                )
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
        elapsed = time.monotonic() - start
        check(
            process.returncode == expected,
            f"{label} exit {process.returncode}, expected {expected}",
        )
        check(
            not any(
                marker in stdout + stderr
                for marker in (
                    b"PRIVATE_AUTH",
                    b"PRIVATE_COOKIE",
                    b"PRIVATE_STALL",
                    b"PRIVATE_DENIED",
                    b"PRIVATE_ID",
                    B64.encode(),
                )
            ),
            label + " disclosed metadata or a private status",
        )
        if "--show-messages" not in extra:
            check(
                not any(
                    marker in stdout + stderr for marker in (b"PRIVATE", b"x-initial", b"x-final")
                ),
                label + " disclosed a body or metadata",
            )
        if scenario == "reflection":
            check(
                call.methods
                == [
                    f"/grpc.reflection.{version}.ServerReflection/ServerReflectionInfo"
                    for version in ("v1", "v1alpha")
                ],
                "Reflection fallback did not stop after v1 and v1alpha",
            )
        elif scenario == "blocked":
            check(not call.methods, "Invalid input reached the gRPC server")
        else:
            check(call.methods == ["/rill.kit.Echo/" + mode], label + " wrong method")
            check(call.ended.wait(3), label + " did not terminate on the server")
            check(call.messages == [WIRE], label + " wire content or cardinality changed")
            check(
                call.metadata.get("x-review") == "PRIVATE_ID"
                and call.metadata.get("x-check-bin") == BINARY,
                label + " metadata mismatch",
            )
            check(
                call.deadline is not None and 0 < call.deadline <= timeout + 0.5,
                label + " missing or unbounded server deadline",
            )
            if scenario == "deadline":
                check(0.75 <= elapsed < 5, label + " did not respect timeout")
        return stdout

    invoke("Unary", [], "reflection", 3)
    for source, path in (("proto", proto), ("descriptor", descriptor)):
        for mode, count in METHODS.items():
            output = root / f"{source} {mode}.json"
            result = json.loads(invoke(mode, ["--" + source, path], extra=["--output", output]))
            check(
                result == {"sent": 1, "received": count, "failures": 0},
                f"{source} {mode} counters changed",
            )
            check(json.loads(output.read_bytes()) == MESSAGE, f"{source} {mode} output mismatch")

    invoke("Unary", ["--proto", imported], "blocked", 3)
    imported_result = invoke("Unary", ["--proto", imported, "--proto-include", root])
    check(
        json.loads(imported_result) == {"sent": 1, "received": 1, "failures": 0},
        "Include path or bundled protobuf imports failed",
    )
    schema = ["--descriptor", descriptor]
    verbose = invoke("Unary", schema, extra=["--show-messages"])
    for marker in [
        b"x-initial: accepted",
        b"x-final: complete",
        b"authorization: [REDACTED]",
        b"set-cookie: [REDACTED]",
        b"gRPC status OK",
    ]:
        check(marker in verbose, "Explicit gRPC metadata/status missing")
    denied = invoke("Unary", schema, "denied", 3, ["--show-messages"])
    check(b"server text omitted" in denied, "Non-OK gRPC status missing")
    for option in ("grpc-forbidden:value", "invalid-bin:not-base64!"):
        invoke("Unary", schema, "blocked", 3, ["--metadata", option])
    invoke("Missing", schema, "blocked", 2)
    for mode in METHODS:
        invoke(mode, schema, "cancel", 130)
        summary = json.loads(invoke(mode, schema, "deadline", 3))
        check(
            summary["failures"] == 1 and summary["received"] == 0,
            mode + " timeout summary incorrect",
        )
    check(all(file.read_bytes() == data for file, data in inputs.items()), "Input file changed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--cli", type=Path, required=True, help="Installed Rill CLI with bundled protoc"
    )
    binary = parser.parse_args().cli.resolve(strict=True)
    pin = (HERE / "grpc-requirements.txt").read_text(encoding="utf-8").strip()
    check(pin == "grpcio==" + grpc.__version__, "Install the kit's exact grpcio pin first.")
    digest = hashlib.sha256(binary.read_bytes()).hexdigest()
    observer = Observer()
    with tempfile.TemporaryDirectory(prefix="Rill gRPC ") as folder:
        with running(port=0, interceptors=(observer,)) as (_, port):
            verify(binary, Path(folder).resolve(), port, observer)
    check(
        hashlib.sha256(binary.read_bytes()).hexdigest() == digest,
        "CLI changed during verification.",
    )
    print(
        json.dumps(
            {
                "result": "passed",
                "cliSHA256": digest,
                "grpcio": grpc.__version__,
                "architecture": platform.machine(),
                "macOS": platform.mac_ver()[0],
                "messagesReceivedPerCall": METHODS,
                "schemaInputs": ["proto", "descriptor"],
                "imports": ["--proto-include", "google/protobuf/timestamp.proto"],
                "reflectionRefused": ["v1", "v1alpha"],
                "cancelled": len(METHODS),
                "timedOut": len(METHODS),
                "metadata": ["text", "binary", "redaction"],
                "transport": "plaintext loopback",
            },
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
