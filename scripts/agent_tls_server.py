"""Stock macOS Apache on private loopback ports, independent of Rill and Keychain."""

import socket
import subprocess
import tempfile
import time
from contextlib import ExitStack, contextmanager
from pathlib import Path

HTTPS = {"public", "host", "expired"}
MTLS = {"partner", "lapsed", "missing", "decline"}


def _serial(certificate):
    result = subprocess.check_output(
        ["/usr/bin/openssl", "x509", "-in", certificate, "-noout", "-serial"],
        stderr=subprocess.DEVNULL,
        timeout=5,
    )
    return int(result.partition(b"=")[2], 16)


class _Service:
    def __init__(self, root, ports, server):
        self._root = root
        self._server = server
        self._serials = {
            case: _serial(root.parent / ("lapsed.pem" if case == "lapsed" else "client.pem"))
            for case in ports
            if case in MTLS
        }
        self.origins = {case: f"https://localhost:{port}" for case, port in ports.items()}

    def expired_client_rejections(self):
        """Distinguish a peer rejecting the expired client from a generic handshake error."""
        if "lapsed" not in self.origins:
            return 0
        return (
            (self._root / "lapsed.errors")
            .read_bytes()
            .count(b"AH02276: Certificate Verification: Error (10):")
        )

    def counts(self):
        if self._server.poll() is not None:
            raise RuntimeError("Independent HTTPS service exited during the trial")
        totals = {}
        for case in self.origins:
            # mod_ssl logs this once per accepted connection, even on failed handshakes.
            connections = (self._root / f"{case}.errors").read_bytes().count(b"AH01964:")
            rows = (self._root / f"{case}.access").read_text().splitlines()
            verified = unexpected = 0
            for row in rows:
                exact, status, peer, serial = row.split()
                if case in MTLS:
                    valid = peer == "SUCCESS" and int(serial, 16) == self._serials[case]
                    verified += int(valid and status == "200")
                else:
                    valid = peer == "NONE" and serial == "-"
                if (
                    not valid
                    or exact != "1"
                    or status != "200"
                    or case not in {"public", "partner"}
                ):
                    unexpected += 1
            totals[case] = dict(
                connections=connections,
                requests=len(rows),
                verified=verified,
                unexpected=unexpected,
            )
        return totals


def _configuration(root, ports):
    document = root / "public"
    if not str(document).isprintable() or any(c in str(document) for c in '"\\$'):
        raise ValueError("Unsupported temporary directory")
    document.mkdir()
    (document / "status").write_text("ready")
    modules = ("mpm_prefork", "unixd", "authz_core", "log_config", "setenvif", "ssl")
    config = [f"LoadModule {name}_module /usr/libexec/apache2/mod_{name}.so" for name in modules]
    config.append(f"""
ServerName localhost
PidFile httpd.pid
ErrorLog startup.log
DefaultRuntimeDir .
DocumentRoot public
Timeout 5
KeepAlive Off
LogLevel warn ssl:info
<Directory />
    Require all denied
</Directory>
<Directory "{document}">
    Require all granted
    ForceType text/plain
</Directory>
SetEnvIfExpr "%{{REQUEST_METHOD}} == 'GET' && %{{REQUEST_URI}} == '/status' && -z %{{QUERY_STRING}}" exact
""")
    for case, port in ports.items():
        certificate = case if case in {"host", "expired"} else "server"
        config.append(f"""
Listen 127.0.0.1:{port}
<VirtualHost 127.0.0.1:{port}>
    ServerName localhost
    SSLEngine on
    SSLProtocol -all +TLSv1.2
    SSLCertificateFile ../{certificate}.pem
    SSLCertificateKeyFile ../{certificate}.key
    SSLCACertificateFile ../ca.pem
    SSLVerifyClient {"require" if case in MTLS else "none"}
    ErrorLog {case}.errors
    CustomLog {case}.access "%{{exact}}e %>s %{{SSL_CLIENT_VERIFY}}x %{{SSL_CLIENT_M_SERIAL}}x"
</VirtualHost>
""")
    (root / "httpd.conf").write_text("\n".join(config))


@contextmanager
def apache(root: Path, cases: list[str]):
    """Serve GET /status until the trial finishes. Never launch a system service."""
    if not cases or len(set(cases)) != len(cases) or not set(cases) <= HTTPS | MTLS:
        raise ValueError("Expected distinct HTTPS trial cases")
    with tempfile.TemporaryDirectory(dir=root.resolve(), prefix="apache-") as directory:
        work = Path(directory)
        ports = {}
        with ExitStack() as reservations:
            for case in cases:
                listener = reservations.enter_context(socket.socket())
                listener.bind(("127.0.0.1", 0))
                ports[case] = listener.getsockname()[1]
            _configuration(work, ports)
        with subprocess.Popen(
            ["/usr/sbin/httpd", "-X", "-d", work, "-f", "httpd.conf"],
            cwd=work,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        ) as server:
            try:
                # A readiness probe would itself be an extra connection.
                for _ in range(100):
                    if server.poll() is not None:
                        raise RuntimeError("Independent HTTPS service could not start")
                    if (work / "httpd.pid").is_file():
                        break
                    time.sleep(0.05)
                else:
                    raise TimeoutError("Independent HTTPS service did not become ready")
                yield _Service(work, ports, server)
            finally:
                if server.poll() is None:
                    server.terminate()
                    try:
                        server.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        server.kill()
                        server.wait()
