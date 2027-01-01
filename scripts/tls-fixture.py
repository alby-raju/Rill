"""Generate disposable local TLS/mTLS fixtures. Never uses a personal Keychain."""

import base64
import json
import os
import ssl
import subprocess
import sys
import threading
import uuid
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from socketserver import TCPServer
from urllib.parse import parse_qs

root = Path(sys.argv[1])
root.mkdir(parents=True, exist_ok=True)
os.chmod(root, 0o700)
os.umask(0o077)


def openssl(*args):
    subprocess.run(
        ["openssl", *args], cwd=root, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE
    )


# The system LibreSSL and Homebrew OpenSSL defaults differ. Make the CA,
# key usages and chain identifiers explicit for strict X.509 verification.
(root / "root.cnf").write_text(
    "[req]\ndistinguished_name=dn\nx509_extensions=ca\n[dn]\n[ca]\n"
    "basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n"
    "subjectKeyIdentifier=hash\n"
)
identifiers = "subjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always\n"
openssl(
    "req",
    "-config",
    "root.cnf",
    "-x509",
    "-sha256",
    "-newkey",
    "rsa:2048",
    "-nodes",
    "-days",
    "2",
    "-subj",
    "/CN=RillFixtureRoot",
    "-keyout",
    "ca.key",
    "-out",
    "ca.pem",
)
for kind, usage, subject in [
    ("server", "serverAuth", "localhost"),
    ("client", "clientAuth", "RillFixtureClient"),
]:
    openssl(
        "req",
        "-newkey",
        "rsa:2048",
        "-nodes",
        "-subj",
        "/CN=" + subject,
        "-keyout",
        kind + ".key",
        "-out",
        kind + ".csr",
    )
    extension = (
        identifiers
        + "basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage="
        + usage
        + "\n"
    )
    if kind == "server":
        extension += "subjectAltName=DNS:localhost\n"
    (root / (kind + ".ext")).write_text(extension)
    openssl(
        "x509",
        "-req",
        "-in",
        kind + ".csr",
        "-CA",
        "ca.pem",
        "-CAkey",
        "ca.key",
        "-CAcreateserial",
        "-days",
        "2",
        "-extfile",
        kind + ".ext",
        "-out",
        kind + ".pem",
    )
openssl("x509", "-in", "ca.pem", "-outform", "DER", "-out", "ca.der")
openssl("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "ec-client.key")
openssl(
    "req",
    "-new",
    "-key",
    "ec-client.key",
    "-subj",
    "/CN=RillFixtureECClient",
    "-out",
    "ec-client.csr",
)
openssl(
    "x509",
    "-req",
    "-in",
    "ec-client.csr",
    "-CA",
    "ca.pem",
    "-CAkey",
    "ca.key",
    "-CAcreateserial",
    "-days",
    "2",
    "-extfile",
    "client.ext",
    "-out",
    "ec-client.pem",
)
for name, cipher in [("client", "aes-256-cbc"), ("ec-client", "aes-128-cbc")]:
    openssl(
        "pkcs8",
        "-topk8",
        "-in",
        name + ".key",
        "-out",
        name + "-encrypted.pem",
        "-v2",
        cipher,
        "-passout",
        "pass: rill-fixture ",
    )
openssl(
    "pkcs12",
    "-export",
    "-in",
    "client.pem",
    "-inkey",
    "client.key",
    "-certfile",
    "ca.pem",
    "-out",
    "client.p12",
    "-passout",
    "pass:rill-fixture",
    "-keypbe",
    "PBE-SHA1-3DES",
    "-certpbe",
    "PBE-SHA1-3DES",
    "-macalg",
    "sha1",
)

# A separate intermediate chain proves file-run clients actually send supplied chain certificates.
openssl(
    "req",
    "-newkey",
    "rsa:2048",
    "-nodes",
    "-subj",
    "/CN=RillFixtureIntermediate",
    "-keyout",
    "intermediate.key",
    "-out",
    "intermediate.csr",
)
(root / "intermediate.ext").write_text(
    identifiers
    + "basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\n"
)
openssl(
    "x509",
    "-req",
    "-in",
    "intermediate.csr",
    "-CA",
    "ca.pem",
    "-CAkey",
    "ca.key",
    "-CAcreateserial",
    "-days",
    "2",
    "-extfile",
    "intermediate.ext",
    "-out",
    "intermediate.pem",
)
openssl(
    "x509",
    "-req",
    "-in",
    "client.csr",
    "-CA",
    "intermediate.pem",
    "-CAkey",
    "intermediate.key",
    "-CAcreateserial",
    "-days",
    "2",
    "-extfile",
    "client.ext",
    "-out",
    "chained-client.pem",
)
(root / "client-bundle.pem").write_bytes(
    (root / "chained-client.pem").read_bytes() + (root / "intermediate.pem").read_bytes()
)
(root / "client-ca-chain.pem").write_bytes(
    (root / "intermediate.pem").read_bytes() + (root / "ca.pem").read_bytes()
)
openssl(
    "pkcs12",
    "-export",
    "-in",
    "chained-client.pem",
    "-inkey",
    "client.key",
    "-certfile",
    "client-ca-chain.pem",
    "-out",
    "chained-client.p12",
    "-passout",
    "pass:rill-fixture",
    "-keypbe",
    "PBE-SHA1-3DES",
    "-certpbe",
    "PBE-SHA1-3DES",
    "-macalg",
    "sha1",
)


if sys.argv[2:] == ["--materials-only"]:
    sys.exit(0)


class Server(ThreadingHTTPServer):
    def get_request(self):
        # TCPServer otherwise drops accept-time handshake failures silently.
        try:
            return super().get_request()
        except ssl.SSLError as error:
            print(
                f"TLS port {self.server_port}: {error.reason}, "
                f"verify={getattr(error, 'verify_code', None)}",
                flush=True,
            )
            raise

    def server_bind(self):
        TCPServer.server_bind(self)
        self.server_name = "127.0.0.1"
        self.server_port = self.server_address[1]
        self.short_grants = deque(maxlen=16)
        self.grant_lock = threading.Lock()


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path == "/oauth/redirect":
            self.send_response(307)
            self.send_header("Location", "/oauth/token")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path not in ("/oauth/token", "/oauth/short-token"):
            self.send_error(404)
            return
        length = int(self.headers.get("Content-Length", "0"))
        if not 0 < length <= 4096:
            self.send_error(413)
            return
        fields = parse_qs(self.rfile.read(length).decode(), max_num_fields=8)
        expected = {"grant_type": ["client_credentials"], "scope": ["orders.read"]}
        client = "fixture-oauth-client"
        secret = "fixture-oauth-secret"
        auth = self.headers.get("Authorization")
        basic = "Basic " + base64.b64encode(f"{client}:{secret}".encode()).decode()
        if auth is None:
            expected.update(client_id=[client], client_secret=[secret])
        allowed = fields == expected and auth in (None, basic)
        token = "fixture-issued-token"
        lifetime = 3600
        if allowed and self.path == "/oauth/short-token":
            lifetime = 3
            token += "-" + uuid.uuid4().hex
            with self.server.grant_lock:
                self.server.short_grants.append("Bearer " + token)
        body = json.dumps(
            {"token_type": "Bearer", "access_token": token, "expires_in": lifetime}
            if allowed
            else {"error": "invalid_client", "error_description": "fixture-private-error"}
        ).encode()
        self.send_response(200 if allowed else 400)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/redirect-second":
            self.send_response(302)
            self.send_header("Location", "https://localhost:18752/client-ec")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path in ["/redirect-same", "/redirect-cross"]:
            self.send_response(302)
            self.send_header(
                "Location",
                "/json" if self.path == "/redirect-same" else "https://localhost:18751/json",
            )
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        expected_client = {
            "/client-rsa": "RillFixtureClient",
            "/client-ec": "RillFixtureECClient",
        }.get(self.path)
        status = 200
        if self.path in ("/oauth/protected", "/mcp/second"):
            if self.headers.get_all("Authorization") != ["Bearer fixture-issued-token"]:
                status = 401
        if self.path == "/mcp/basic":
            credential = base64.b64encode(b"tester:private-basic-marker").decode()
            if self.headers.get_all("Authorization") != ["Basic " + credential]:
                status = 401
        if self.path == "/mcp/key":
            if self.headers.get_all("X-Partner") != ["private-key-marker"]:
                status = 401
        if self.path == "/mcp/public" and (
            self.headers.get("Authorization") or self.headers.get("X-Partner")
        ):
            status = 403
        if self.path == "/oauth/consume":
            # Require a newly issued grant on each visit, without checking the fixture clock.
            with self.server.grant_lock:
                try:
                    self.server.short_grants.remove(self.headers.get("Authorization"))
                except ValueError:
                    status = 401
        if expected_client:
            peer = self.connection.getpeercert()
            subject = dict(pair for group in (peer or {}).get("subject", ()) for pair in group)
            if subject.get("commonName") != expected_client:
                status = 403
        if self.path == "/mcp-app/openapi.json":
            if self.headers.get("Authorization"):
                status = 403
            body = b"""{
              "openapi":"3.0.3",
              "components":{"securitySchemes":{
                "staff":{"type":"http","scheme":"bearer"},
                "other":{"type":"http","scheme":"bearer"}
              }},
              "security":[{"staff":[]}],
              "paths":{
                "/oauth/protected":{"get":{"operationId":"summary","responses":{"200":{}}}},
                "/mcp/second":{"get":{"operationId":"delivery","responses":{"200":{}}}},
                "/mcp/public":{"get":{"operationId":"public","security":[],"responses":{"200":{}}}},
                "/alternative":{"get":{"operationId":"another","security":[{"other":[]}],"responses":{"200":{}}}}
              }
            }"""
        elif self.path == "/private/spec":
            if self.headers.get_all("Authorization") != ["Bearer fixture-download-only"]:
                status = 401
            body = b"""{
              "openapi":"3.1.0",
              "components":{"securitySchemes":{"session":{"type":"http","scheme":"bearer"}}},
              "paths":{"/oauth/protected":{"get":{"security":[{"session":[]}],
                "responses":{"200":{"content":{"application/json":{"schema":{
                "type":"object","required":["message"],"properties":{"message":{"type":"string"}}
                }}}}}}}}
            }"""
        elif self.path == "/payload":
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 <= length <= 1024 * 1024:
                self.send_error(413)
                return
            body = self.rfile.read(length)
        elif self.path in ("/session-echo", "/echo/account"):
            body = json.dumps({"headers": dict(self.headers)}).encode()
        else:
            body = b'{"message":"TLS fixture"}'
        self.send_response(status)
        if self.path == "/echo/secure-login":
            self.send_header("Set-Cookie", "private=secret; Path=/echo; Secure; HttpOnly")
        self.send_header("X-Fixture", "RillTLS")
        self.send_header("X-Fixture-TLS", self.connection.version())
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


servers = []
for port, require_client in [(18750, False), (18751, True), (18752, True)]:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(root / "server.pem", root / "server.key")
    if require_client:
        context.load_verify_locations(root / "ca.pem")
        context.verify_mode = ssl.CERT_REQUIRED
        # OpenSSL 4.1 offers 33 signature schemes in a TLS 1.3 CertificateRequest.
        # Apple's LibreSSL 3.3.6 rejects that list before it sends any identity.
        # Advertise the schemes for our RSA and P-256 keys. Keep TLS negotiation,
        # server authentication and mandatory client chain verification intact.
        if hasattr(context, "set_client_sigalgs"):
            context.set_client_sigalgs(
                "rsa_pss_rsae_sha256:ecdsa_secp256r1_sha256:rsa_pkcs1_sha256"
            )
    server = Server(("127.0.0.1", port), Handler)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    servers.append(server)
    threading.Thread(target=server.serve_forever, daemon=True).start()
print(f"TLS fixtures ready ({ssl.OPENSSL_VERSION})", flush=True)
threading.Event().wait()
