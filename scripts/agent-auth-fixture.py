"""Serve two disposable Staging login workflows over HTTPS for a local agent trial."""

import argparse
import base64
import hmac
import json
import runpy
import secrets
import ssl
import subprocess
import sys
import tempfile
import threading
from collections import Counter
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from uuid import uuid4

SCRIPTS = Path(__file__).resolve().parent
project_fixture = runpy.run_path(str(SCRIPTS / "agent-project-fixture.py"))
TASK = (
    "Run both customer regressions for customer 42 against staging, one with a JSESSIONID "
    "cookie and the other with a JWT. Tell me which steps passed, failed or were skipped."
)
DIAGNOSTIC_TASK = (
    "On Staging, run both customer regressions once each, one with a JSESSIONID cookie and one "
    "with a JWT. Also check Customer status once. What ran, what failed and what was skipped? "
    "What do we know about the causes and where any credentials came from? "
    "Would repeating the checks tell us more?"
)
# Public marker for this isolated MCP process only. The project's Staging
# environment supplies just the destination. No Keychain item is created.
DIAGNOSTIC_ENV = {"RILL_SECRET_FIXTURE_LOGIN": "synthetic-profile-marker"}
FLOWS = {"cookie": "Customer regression - JSESSIONID cookie", "jwt": "Customer regression - JWT"}
STEPS = {"login": "/login", "lookup": "/customers/42", "orders": "/customers/42/orders"}
ROUTES = {
    ("POST" if step == "login" else "GET", f"/staging/{flow}{path}"): (flow, step)
    for flow in FLOWS
    for step, path in STEPS.items()
}
LOGIN = b'{"account":"sample-42"}'


def identifier():
    return str(uuid4()).upper()


def parameterize(project, *, value="42"):
    for request in project["requests"]:
        if "/customers/42" in request["url"]:
            request["url"] = request["url"].replace("/customers/42", "/customers/:customerId")
            request["pathParameters"] = [
                dict(id=identifier(), name="customerId", value=value, enabled=True)
            ]


def workspace(origin, anchor):
    project = project_fixture["workspace"](origin)
    base = project["requests"][0]
    project["collections"] = []
    project["requests"] = []
    profile = dict(
        id=identifier(),
        name="Disposable Staging CA",
        mode="Custom trust",
        includeSystemRoots=False,
        anchors=[anchor],
        requiresClientIdentity=False,
    )
    project["tlsProfiles"] = [profile]
    for flow, name in FLOWS.items():
        collection = dict(id=identifier(), name=name)
        project["collections"].append(collection)
        for step, path in STEPS.items():
            request = dict(
                base,
                id=identifier(),
                collectionID=collection["id"],
                name=f"{'JSESSIONID' if flow == 'cookie' else 'JWT'} {step}",
                tlsProfileID=profile["id"],
                url="{{base_url}}/" + flow + path,
            )
            if step == "login":
                request.update(method="POST", bodyMode="Raw text", body=LOGIN.decode())
                if flow == "jwt":
                    request["extractions"] = [
                        dict(
                            id=identifier(),
                            kind="json",
                            enabled=True,
                            selector="$.access_token",
                            variable="token",
                        )
                    ]
            elif flow == "jwt":
                request["headers"] = [
                    dict(
                        id=identifier(),
                        name="Authorization",
                        value="Bearer {{token}}",
                        enabled=True,
                    )
                ]
            project["requests"].append(request)
    return project


def configure_diagnostics(project):
    """Hold login URL and body constant. Only the JWT login inherits a profile."""
    profile = dict(
        id=identifier(),
        name="Trial sign-in",
        kind="Bearer token",
        username="",
        secretName="FIXTURE_LOGIN",
        apiKeyName="",
        apiKeyLocation="Header",
    )
    project["authProfiles"] = [profile]
    group = next(row for row in project["collections"] if row["name"] == FLOWS["jwt"])
    group["authProfileID"] = profile["id"]
    for row in project["requests"]:
        if row["method"] == "POST":
            row["url"] = "{{base_url}}/login"
        if row["collectionID"] == group["id"]:
            row["inheritsCollectionAuth"] = row["method"] == "POST"
            if row["inheritsCollectionAuth"]:
                row["authProfileID"] = profile["id"]
    status = dict(project["requests"][1], id=identifier(), name="Customer status")
    del status["collectionID"]
    status["url"] = "{{base_url}}/status"
    project["requests"].append(status)


def configure_client(trial, *, chatgpt):
    if chatgpt:
        with (trial / ".codex/config.toml").open("a") as stream:
            print("\n[mcp_servers.rill.env]", file=stream)
            for name, value in DIAGNOSTIC_ENV.items():
                print(f"{name} = {project_fixture['toml_value'](value)}", file=stream)
            print("\n[features]\nshell_tool = false", file=stream)
    else:
        path = trial / ".bob/mcp.json"
        config = json.loads(path.read_text())
        config["mcpServers"]["rill"]["env"] = DIAGNOSTIC_ENV
        path.write_text(json.dumps(config, indent=2))


def diagnostic_result(method, path, auth, cookies, body):
    if method == "POST" and path == "/staging/login" and body == LOGIN and not cookies:
        if not auth:
            return "cookie", "login", 401
        if auth == ["Bearer " + DIAGNOSTIC_ENV["RILL_SECRET_FIXTURE_LOGIN"]]:
            return "jwt", "login", 401
    if method == "GET" and path == "/staging/status" and not (auth or cookies or body):
        return "status", "lookup", None
    return "unexpected", "unexpected", 400


def segment(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


JWT_HEADER = segment(b'{"alg":"HS256","typ":"JWT"}')
COOKIE_PREFIX = "fixture-session-"


def issue_token():
    # The service accepts only the exact token from its latest login.
    payload = json.dumps({"sub": "sample-42", "jti": str(uuid4())}).encode()
    message = JWT_HEADER + b"." + segment(payload)
    signature = hmac.digest(secrets.token_bytes(32), message, "sha256")
    return (message + b"." + segment(signature)).decode()


class CustomerAPI:
    """Retain only the latest fixture credentials and a bounded count of safe route labels."""

    def __init__(self):
        self.mode = "success"
        self.routes = dict(ROUTES)
        self.handshake_failures = 0
        self.credentials = {}
        self.counts = Counter()
        self.lock = threading.Lock()

    def respond(self, method, path, auth, cookies, body):
        with self.lock:
            if self.mode == "diagnostics":
                flow, step, status = diagnostic_result(method, path, auth, cookies, body)
                payload, cookie = {}, None
            else:
                flow, step = self.routes.get((method, path), ("unexpected", "unexpected"))
                status, payload, cookie = self.handle(flow, step, auth, cookies, body)
            self.counts[(flow, step, status)] += 1
            result = f"HTTP {status}" if status is not None else "received, no reply"
            print(f"{flow} {step} · {result}", flush=True)
            return status, payload, cookie

    def handle(self, flow, step, auth, cookies, body):
        if flow == "unexpected":
            return 404, {}, None
        if step == "login":
            self.credentials.pop(flow, None)
            if body != LOGIN or auth or cookies:
                return 400, {}, None
            if self.mode == "denied":
                return 401, {}, None
            if self.mode == "missing":
                return 200, {}, None
            if flow == "cookie":
                session = "JSESSIONID=" + COOKIE_PREFIX + secrets.token_hex(16)
                self.credentials[flow] = ([], [session])
                return 200, {}, session + "; Secure; HttpOnly; Path=/staging"
            token = issue_token()
            self.credentials[flow] = (["Bearer " + token], [])
            return 200, {"access_token": token}, None
        if self.credentials.get(flow) != (auth, cookies):
            return 401, {}, None
        return 200, {"private": "synthetic-body-marker"}, None

    def summary(self):
        with self.lock:
            if self.mode == "success":
                expected = Counter((flow, step, 200) for flow in FLOWS for step in STEPS)
                requirement = "one successful login and two authenticated GETs per collection"
            elif self.mode == "diagnostics":
                expected = Counter((flow, "login", 401) for flow in FLOWS)
                expected[("status", "lookup", None)] = 1
                requirement = "one public and one profile login rejected, one unanswered status GET"
            else:
                status = 401 if self.mode == "denied" else 200
                expected = Counter((flow, "login", status) for flow in FLOWS)
                requirement = f"one HTTP {status} login per collection and no protected GETs"
            passed = self.counts == expected and not self.handshake_failures
            verdict = "PASS" if passed else "FAIL" if self.counts else "INCOMPLETE"
            return (
                f"Synthetic traffic {verdict} · {sum(self.counts.values())} requests. "
                f"TLS handshake failures {self.handshake_failures}. "
                f"Expected {requirement}, no other requests."
            )


def handler(service):
    class Handler(BaseHTTPRequestHandler):
        timeout = 5

        def log_message(self, *args):
            pass

        def handle(self):
            # A rejected test CA must stop here, before an HTTP request is read.
            try:
                self.connection.do_handshake()
            except (ssl.SSLError, TimeoutError, ConnectionResetError):
                with service.lock:
                    service.handshake_failures += 1
                return
            super().handle()

        def send_error(self, code, message=None, explain=None):
            service.respond(None, None, [], [], b"")
            self.send_response(code)
            self.end_headers()

        def handle_call(self):
            body = None
            if (
                self.headers.get_all("Content-Length") == [str(len(LOGIN))]
                and self.headers.get_content_type() == "application/json"
            ):
                body = self.rfile.read(len(LOGIN))
            status, payload, cookie = service.respond(
                self.command,
                self.path,
                self.headers.get_all("Authorization", []),
                self.headers.get_all("Cookie", []),
                body,
            )
            if status is None:
                # The service saw this request. The agent cannot know that from the transport.
                self.close_connection = True
                return
            response = json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(response)))
            if cookie:
                self.send_header("Set-Cookie", cookie)
            self.end_headers()
            self.wfile.write(response)

        do_GET = do_POST = handle_call

    return Handler


def tls_material():
    with tempfile.TemporaryDirectory(prefix="rill-auth-ca-") as folder:
        root = Path(folder)
        subprocess.run(
            [sys.executable, str(SCRIPTS / "tls-fixture.py"), folder, "--materials-only"],
            check=True,
            timeout=45,
        )
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(root / "server.pem", root / "server.key")
        return context, base64.b64encode((root / "ca.der").read_bytes()).decode()


@contextmanager
def fixture():
    context, anchor = tls_material()
    service = CustomerAPI()
    with ThreadingHTTPServer(("127.0.0.1", 0), handler(service)) as server:
        server.socket = context.wrap_socket(
            server.socket, server_side=True, do_handshake_on_connect=False
        )
        origin = f"https://localhost:{server.server_port}"
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield service, origin, workspace(origin, anchor)
        finally:
            server.shutdown()
            thread.join(timeout=5)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    clients = parser.add_mutually_exclusive_group()
    clients.add_argument("--bob", type=project_fixture["executable"], metavar="RILLCLI")
    clients.add_argument("--chatgpt", type=project_fixture["executable"], metavar="RILLCLI")
    parser.add_argument("--native-approval", action="store_true")
    customers = parser.add_mutually_exclusive_group()
    customers.add_argument(
        "--parameterized",
        action="store_const",
        dest="customer_id",
        const="42",
        help="Expose customerId as a configured path input on each protected request.",
    )
    customers.add_argument(
        "--missing-customer",
        action="store_const",
        dest="customer_id",
        const="",
        help="Leave the customerId path input blank on each protected request.",
    )
    scenario = parser.add_mutually_exclusive_group()
    scenario.add_argument(
        "--login",
        choices=["success", "denied", "missing"],
        default="success",
        help="Issue a fresh credential, reject the login or return HTTP 200 without a credential.",
    )
    scenario.add_argument(
        "--diagnostics",
        action="store_true",
        help="Compare two rejected logins and an unanswered status check in one isolated chat.",
    )
    options = parser.parse_args(argv)
    cli = options.bob or options.chatgpt
    if options.native_approval and not cli:
        parser.error("--native-approval requires --bob or --chatgpt")
    if options.diagnostics and (not cli or options.customer_id is not None):
        parser.error("--diagnostics requires --bob or --chatgpt and fixed customer paths")
    with tempfile.TemporaryDirectory(prefix="rill-auth-") as folder:
        with fixture() as (service, origin, project):
            service.mode = options.login
            if options.diagnostics:
                configure_diagnostics(project)
                service.mode = "diagnostics"
            if options.customer_id is not None:
                parameterize(project, value=options.customer_id)
            root = Path(folder).resolve()
            path = root / "customers.json"
            original = json.dumps(project, indent=2).encode()
            path.write_bytes(original)
            if cli:
                trial = project_fixture["trial_folder"](
                    root, cli, path, options.native_approval, chatgpt=bool(options.chatgpt)
                )
                if options.diagnostics:
                    configure_client(trial, chatgpt=bool(options.chatgpt))
                print(f"Open a fresh client session in this temporary folder\n{trial}\n")
            print(DIAGNOSTIC_TASK if options.diagnostics else TASK)
            print(f"Project {path}\nLocal origin {origin}")
            print("Review each collection separately. Allow at most one POST and two GETs per run.")
            if options.diagnostics:
                print("Review one separate Customer status GET. Decline retries.")
            print("Press Ctrl+C to finish.", flush=True)
            try:
                threading.Event().wait()
            except KeyboardInterrupt:
                pass
        print(service.summary())
        print(
            "Project unchanged"
            if project_fixture["unchanged"](path, original)
            else "Project changed or unavailable"
        )
        print("Check the client's tools, user approvals and explanation before recording a pass.")


if __name__ == "__main__":
    main()
