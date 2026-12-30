"""Issue disposable certificates for the independent macOS Apache trial."""

import os
import secrets
import stat
import subprocess
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path


def generate(root: Path) -> str:
    """Populate a private trial directory and return the import passphrase in memory."""
    info = root.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("Expected a private trial directory owned by this user")

    password = secrets.token_hex(32)
    trial = secrets.token_hex(6)
    now = datetime.now(timezone.utc)

    def timestamp(hours):
        return (now + timedelta(hours=hours)).strftime("%Y%m%d%H%M%SZ")

    # Only the three server keys leave this directory in plaintext. Keep the CA
    # and client keys outside the service document root, then discard them.
    with tempfile.TemporaryDirectory(dir=root) as directory:
        work = Path(directory)
        (work / "request.cnf").write_text("[req]\ndistinguished_name=dn\n[dn]\n")

        def openssl(*args, data=b""):
            # Homebrew OpenSSL supports explicit start and end dates. The system
            # LibreSSL cannot create the two deliberately expired certificates.
            subprocess.run(
                ["/opt/homebrew/bin/openssl", *args],
                cwd=work,
                input=data,
                capture_output=True,
                env={},
                timeout=30,
                check=True,
            )

        def issue(name, extensions, *, start=-1, end=24):
            issuer = [] if name == "ca" else ["-CA", "ca.pem", "-CAkey", "ca.key"]
            fields = [arg for field in extensions for arg in ("-addext", field)]
            openssl(
                "req",
                "-config",
                "request.cnf",
                "-x509",
                "-sha256",
                "-newkey",
                "rsa:2048",
                "-noenc",
                "-keyout",
                name + ".key",
                "-out",
                name + ".pem",
                "-subj",
                f"/CN=Rill trial {name} {trial}",
                "-not_before",
                timestamp(start),
                "-not_after",
                timestamp(end),
                *issuer,
                *fields,
            )

        issue(
            "ca",
            [
                "basicConstraints=critical,CA:TRUE,pathlen:0",
                "keyUsage=critical,keyCertSign,cRLSign",
                "subjectKeyIdentifier=hash",
            ],
            start=-48,
            end=48,
        )
        openssl("x509", "-in", "ca.pem", "-outform", "DER", "-out", "ca.der")
        outputs = ["ca.pem", "ca.der"]
        for name in ("server", "host", "expired", "client", "lapsed", "stale"):
            server = name in ("server", "host", "expired")
            extensions = [
                "basicConstraints=critical,CA:FALSE",
                "keyUsage=critical,digitalSignature,keyEncipherment",
                "subjectKeyIdentifier=hash",
                "authorityKeyIdentifier=keyid:always",
                "extendedKeyUsage=" + ("serverAuth" if server else "clientAuth"),
            ]
            if server:
                host = "unrelated.invalid" if name == "host" else "localhost"
                extensions.append("subjectAltName=DNS:" + host)
            issue(name, extensions, start=-24, end=-1 if name in ("expired", "lapsed") else 24)
            outputs.append(name + ".pem")
            if server:
                outputs.append(name + ".key")
                continue
            # Match the macOS PKCS#12 import format used by the existing TLS tests.
            openssl(
                "pkcs12",
                "-export",
                "-in",
                name + ".pem",
                "-inkey",
                name + ".key",
                "-out",
                name + ".p12",
                "-keypbe",
                "PBE-SHA1-3DES",
                "-certpbe",
                "PBE-SHA1-3DES",
                "-macalg",
                "sha1",
                "-passout",
                "stdin",
                data=(password + "\n").encode(),
            )
            outputs.append(name + ".p12")

        for filename in outputs:
            source = work / filename
            source.chmod(0o600)
            # Never replace a pre-existing file in a reused trial directory.
            os.link(source, root / filename)
    return password
