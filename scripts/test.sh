#!/bin/bash
# Run the full test suite with a loopback fixture, including transport tests.
set -euo pipefail
RILL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$RILL_ROOT"
# Build the selected official compiler for source-loading tests; no host protoc lookup.
swift build --product protoc
swift build --product RillCLI
export RILL_TEST_CLI_PATH="$(swift build --show-bin-path)/RillCLI"
export RILL_TEST_PROTOC_PATH="$(swift build --show-bin-path)/protoc"
export RILL_TEST_PROTO_INCLUDE="$RILL_ROOT/.build/checkouts/swift-protobuf/Sources/protobuf/protobuf/src"
RILL_FIXTURE_LOG="$(mktemp -t rill-fixture)"
python3 scripts/http-fixture.py >"$RILL_FIXTURE_LOG" 2>&1 &
RILL_FIXTURE_PID=$!
RILL_TLS_DIRECTORY="$(mktemp -d -t rill-tls)"
RILL_TLS_LOG="$(mktemp -t rill-tls-log)"
python3 scripts/tls-fixture.py "$RILL_TLS_DIRECTORY" >"$RILL_TLS_LOG" 2>&1 &
RILL_TLS_PID=$!
RILL_LIVE_LOG="$(mktemp -t rill-live-log)"
python3 scripts/live-fixture.py >"$RILL_LIVE_LOG" 2>&1 &
RILL_LIVE_PID=$!
RILL_MQTT_LOG="$(mktemp -t rill-mqtt-log)"
python3 scripts/mqtt_fixture.py >"$RILL_MQTT_LOG" 2>&1 &
RILL_MQTT_PID=$!
RILL_AMQP_LOG="$(mktemp -t rill-amqp-log)"
python3 scripts/amqp_fixture.py >"$RILL_AMQP_LOG" 2>&1 &
RILL_AMQP_PID=$!
cleanup() {
  RILL_EXIT_STATUS=$?
  trap - EXIT
  kill "$RILL_FIXTURE_PID" 2>/dev/null || true
  kill "$RILL_TLS_PID" 2>/dev/null || true
  kill "$RILL_LIVE_PID" 2>/dev/null || true
  kill "$RILL_MQTT_PID" 2>/dev/null || true
  kill "$RILL_AMQP_PID" 2>/dev/null || true
  python3 - "$RILL_TLS_DIRECTORY" <<'PY_CLEANUP'
import shutil
import sys

shutil.rmtree(sys.argv[1], ignore_errors=True)
PY_CLEANUP
  if [ "$RILL_EXIT_STATUS" -ne 0 ]; then
    cat "$RILL_FIXTURE_LOG"
    cat "$RILL_TLS_LOG"
    cat "$RILL_LIVE_LOG"
    cat "$RILL_MQTT_LOG"
    cat "$RILL_AMQP_LOG"
  fi
  exit "$RILL_EXIT_STATUS"
}
trap cleanup EXIT
export RILL_TEST_AMQP_URL=amqp://127.0.0.1:18757
export RILL_TEST_MQTT_URL=mqtt://127.0.0.1:18756
export RILL_TEST_LIVE_URL=http://127.0.0.1:18755
export RILL_TEST_BASE_URL=http://127.0.0.1:18749
python3 - "$RILL_AMQP_PID" <<'PY_AMQP'
import os
import socket
import sys
import time

pid = int(sys.argv[1])
for attempt in range(100):
    os.kill(pid, 0)
    try:
        with socket.create_connection(("127.0.0.1", 18757), timeout=0.5) as connection:
            connection.sendall(b"AMQP\0\0\x09\x01")
            if connection.recv(1) == b"\x01":
                time.sleep(0.1)
                os.kill(pid, 0)
                break
    except OSError:
        pass
    time.sleep(0.1)
else:
    raise SystemExit("AMQP fixture failed to start.")
PY_AMQP
python3 - "$RILL_MQTT_PID" <<'PY_MQTT'
import os
import socket
import sys
import time

pid = int(sys.argv[1])
for attempt in range(100):
    os.kill(pid, 0)
    try:
        with socket.create_connection(("127.0.0.1", 18756), timeout=0.5) as connection:
            connection.sendall(bytes.fromhex("100e00044d5154540402001e00027264"))
            if connection.recv(4) == bytes.fromhex("20020000"):
                time.sleep(0.1)
                os.kill(pid, 0)
                break
    except OSError:
        pass
    time.sleep(0.1)
else:
    raise SystemExit("MQTT fixture failed to start.")
PY_MQTT
# Verify the live fixture owns its endpoint before tests can use it.
python3 - "$RILL_LIVE_PID" <<'PY_LIVE'
import http.client
import os
import sys
import time

pid = int(sys.argv[1])
for attempt in range(100):
    os.kill(pid, 0)
    try:
        connection = http.client.HTTPConnection("127.0.0.1", 18755, timeout=0.5)
        connection.request("GET", "/health")
        response = connection.getresponse()
        body = response.read()
        connection.close()
        if response.status == 200 and b"RillLive" in body:
            time.sleep(0.1)
            os.kill(pid, 0)
            break
    except (OSError, http.client.HTTPException):
        pass
    time.sleep(0.1)
else:
    raise SystemExit("Live fixture failed to start.")
PY_LIVE
# Wait for readiness and check ownership so an occupied port cannot hide a
# failed fixture startup.
if ! python3 - "$RILL_FIXTURE_PID" <<'PY'
import http.client
import os
import sys
import time

pid = int(sys.argv[1])
deadline = time.monotonic() + 30
last_error = "No response yet"
while time.monotonic() < deadline:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        sys.exit("The HTTP fixture exited before becoming ready.")
    try:
        connection = http.client.HTTPConnection("127.0.0.1", 18749, timeout=0.5)
        try:
            connection.request("GET", "/json")
            response = connection.getresponse()
            if response.status == 200 and response.getheader("X-Fixture") == "Rill":
                time.sleep(0.1)
                os.kill(pid, 0)
                break
        finally:
            connection.close()
    except (OSError, ValueError, http.client.HTTPException) as error:
        last_error = str(error)
    time.sleep(0.1)
else:
    sys.exit(f"The HTTP fixture did not become ready within 30 seconds: {last_error}")
PY
then
  cat "$RILL_FIXTURE_LOG"
  exit 1
fi
export RILL_TEST_TLS_DIR="$RILL_TLS_DIRECTORY"
export RILL_TEST_TLS_URL=https://localhost:18750
export RILL_TEST_MTLS_URL=https://localhost:18751
export RILL_TEST_SECOND_MTLS_URL=https://localhost:18752
python3 - "$RILL_TLS_PID" "$RILL_TLS_LOG" <<'PY_TLS_READY'
import http.client
import os
import ssl
import sys
import time
from pathlib import Path

pid = int(sys.argv[1])
log = Path(sys.argv[2])
directory = Path(os.environ["RILL_TEST_TLS_DIR"])
deadline = time.monotonic() + 30


def check_alive():
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        sys.exit("The TLS fixture exited before becoming ready.")


# The fixture flushes this marker only after binding all three listeners.
while time.monotonic() < deadline:
    check_alive()
    if b"TLS fixtures ready (" in log.read_bytes():
        break
    time.sleep(0.1)
else:
    sys.exit("The TLS fixture did not bind all listeners within 30 seconds.")

# Only this run's disposable CA can authenticate the servers. Both mTLS
# endpoints also check the peer identity before returning a successful status.
for port, path in [(18750, "/json"), (18751, "/client-rsa"), (18752, "/client-rsa")]:
    check_alive()
    context = ssl.create_default_context(cafile=directory / "ca.pem")
    if path == "/client-rsa":
        context.load_cert_chain(directory / "client.pem", directory / "client.key")
    connection = http.client.HTTPSConnection("localhost", port, timeout=5, context=context)
    try:
        connection.request("GET", path)
        response = connection.getresponse()
        if response.status != 200 or response.getheader("X-Fixture") != "RillTLS":
            sys.exit(f"Unexpected TLS fixture response on port {port}: HTTP {response.status}")
    except (OSError, http.client.HTTPException) as error:
        sys.exit(f"TLS fixture probe failed on port {port}: {error}")
    finally:
        connection.close()
check_alive()
PY_TLS_READY
python3 scripts/verify-cli-team.py --cli "$RILL_TEST_CLI_PATH"
python3 scripts/verify-mcp.py --cli "$RILL_TEST_CLI_PATH"
python3 scripts/verify-mcp-auth.py --cli "$RILL_TEST_CLI_PATH"
python3 scripts/verify-mcp-draft.py --cli "$RILL_TEST_CLI_PATH"
python3 scripts/verify-mcp-mocks.py --cli "$RILL_TEST_CLI_PATH"
python3 scripts/test-http-terminal.py "$RILL_TEST_CLI_PATH" --tls-directory "$RILL_TEST_TLS_DIR"
python3 scripts/test-ad-hoc-transport.py "$RILL_TEST_CLI_PATH" "$RILL_TEST_BASE_URL" --tls-directory "$RILL_TEST_TLS_DIR"
if [[ -n "${RILL_TEST_HTTPIE_PATH:-}" ]]; then
  python3 scripts/compare-httpie-terminal.py "$RILL_TEST_CLI_PATH" "$RILL_TEST_HTTPIE_PATH" \
    "$RILL_TEST_BASE_URL" "$RILL_TEST_TLS_URL" "$RILL_TEST_TLS_DIR/ca.pem"
fi
if command -v node >/dev/null && node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 20 ? 0 : 1)'; then
  export RILL_TEST_NODE_PATH="$(command -v node)"
fi
swift test "$@"
