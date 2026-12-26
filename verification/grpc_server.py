#!/usr/bin/env python3
"""Optional real gRPC echo server; install grpcio in a disposable virtual environment."""

from concurrent import futures
from contextlib import contextmanager

try:
    import grpc
except ImportError:
    raise SystemExit(
        "Optional dependency missing. Follow README.md to install grpc-requirements.txt."
    )


def unary(request, context):
    return request


def server_stream(request, context):
    for _ in range(3):
        if context.is_active():
            yield request


def client_stream(requests, context):
    last = b""
    for index, request in enumerate(requests):
        if index >= 100:
            context.abort(grpc.StatusCode.RESOURCE_EXHAUSTED, "100 messages maximum")
        last = request
    return last


def bidi(requests, context):
    for index, request in enumerate(requests):
        if index >= 100:
            context.abort(grpc.StatusCode.RESOURCE_EXHAUSTED, "100 messages maximum")
        yield request


@contextmanager
def running(port=18994, interceptors=()):
    """Start the same bounded loopback service for manual and automated checks."""
    with futures.ThreadPoolExecutor(max_workers=4) as pool:
        server = grpc.server(
            pool,
            interceptors=interceptors,
            options=[
                ("grpc.max_receive_message_length", 1048576),
                ("grpc.max_send_message_length", 1048576),
            ],
            maximum_concurrent_rpcs=8,
        )
        server.add_generic_rpc_handlers(
            (
                grpc.method_handlers_generic_handler(
                    "rill.kit.Echo",
                    {
                        "Unary": grpc.unary_unary_rpc_method_handler(unary),
                        "ServerStream": grpc.unary_stream_rpc_method_handler(server_stream),
                        "ClientStream": grpc.stream_unary_rpc_method_handler(client_stream),
                        "Bidi": grpc.stream_stream_rpc_method_handler(bidi),
                    },
                ),
            )
        )
        bound = server.add_insecure_port(f"127.0.0.1:{port}")
        if bound == 0:
            raise RuntimeError(f"Port {port} unavailable")
        server.start()
        try:
            yield server, bound
        finally:
            server.stop(0).wait()


if __name__ == "__main__":
    with running() as (server, port):
        print(
            f"gRPC echo ready at 127.0.0.1:{port} (plaintext, proto supplied, no reflection). Ctrl+C stops.",
            flush=True,
        )
        try:
            server.wait_for_termination()
        except KeyboardInterrupt:
            pass
