"""Replay the installed desktop's exported scenario using an independent HTTP client."""

import base64
import http.client
import json
import select
import socket
import subprocess
from urllib.parse import urlsplit


def check_export(cli, folder, output):
    (payload,) = [
        line.split(" ", 1)[1]
        for line in output.splitlines()
        if line.startswith("RILL_INSTALLATION_MOCK ")
    ]
    project = folder / "Exported project.json"
    project.write_bytes(base64.b64decode(payload, validate=True))
    with subprocess.Popen(
        [cli, "mock-serve", "--project", project, "--json", "--control-stdin"],
        cwd=folder,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    ) as server:

        def control(command=None):
            if command:
                server.stdin.write(command + b"\n")
                server.stdin.flush()
            if not select.select([server.stdout], [], [], 10)[0]:
                raise TimeoutError("Mock control did not respond")
            return json.loads(server.stdout.readline())

        try:
            ready = control()
            url = urlsplit(ready["baseURL"])
            assert ready["routeCount"] == 2 and url.hostname == "127.0.0.1" and url.port
            # An oversized declared body must close without a route match or a state change.
            with socket.create_connection((url.hostname, url.port), timeout=4) as peer:
                peer.sendall(
                    b"GET /order HTTP/1.1\r\nHost: localhost\r\nContent-Length: 1048577\r\n\r\n"
                )
                try:
                    assert peer.recv(1) == b""
                except ConnectionResetError:
                    pass
            assert control(b"status")["requestCount"] == 0
            for index, (step, status) in enumerate(((1, 201), (2, 200), (1, 201))):
                if index == 2:
                    assert control(b"reset")["state"] == "reset"
                    assert control(b"status")["requestCount"] == 0
                connection = http.client.HTTPConnection(url.hostname, url.port, timeout=4)
                try:
                    connection.request("GET", "/order")
                    response = connection.getresponse()
                    assert response.status == status and json.loads(response.read()) == {
                        "step": step
                    }
                finally:
                    connection.close()
            assert control(b"status")["requestCount"] == 1
        finally:
            try:
                server.communicate(b"stop\n", timeout=10)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait()
                raise
        assert server.returncode == 0
    print(
        "PASS installed mock sheet, background listener, conflict, oversized input, reset, export and CLI replay"
    )
