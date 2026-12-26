"""Exercise the account and browser service without external network access."""

import importlib.util
import io
import json
import secrets
import sqlite3
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "sync_service", Path(__file__).resolve().parents[1] / "sync_service.py"
)
service = importlib.util.module_from_spec(spec)
spec.loader.exec_module(service)


class ServiceTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.database = Path(directory.name) / "account.db"
        self.invitation = secrets.token_urlsafe()
        self.origin = "https://api.example.test"
        self.app = service.application(
            self.database,
            self.invitation,
            minimum_build=13,
            tools="/trusted/cli",
            origins=[self.origin],
        )
        self.path = "/v1/spaces/sample"
        self.key = self.invitation
        self.key = self.request("/v1/accounts", "POST", expected=201)[0].decode()

    def request(self, path, method="GET", data=b"", expected=200, **headers):
        result = []
        body = self.app(
            {
                "REQUEST_METHOD": method,
                "PATH_INFO": path,
                "HTTP_AUTHORIZATION": "Bearer " + self.key,
                "HTTP_X_RILL_BUILD": "13",
                "wsgi.input": io.BytesIO(data),
                "CONTENT_LENGTH": str(len(data)),
                **headers,
            },
            lambda status, fields: result.extend([status, dict(fields)]),
        )
        self.assertEqual(int(result[0][:3]), expected)
        return b"".join(body), result[1]

    def test_build_and_legacy_conversion(self):
        _, fields = self.request(self.path, expected=426, HTTP_X_RILL_BUILD="12")
        self.assertEqual(fields["X-Rill-Minimum-Build"], "13")
        self.request(self.path, expected=426, HTTP_X_RILL_BUILD="13.2")
        self.request(self.path, "PUT", b"{}", 426, HTTP_IF_NONE_MATCH="*")
        with closing(sqlite3.connect(self.database)) as db, db:
            db.execute(
                "INSERT INTO spaces SELECT account,'sample','legacy',? FROM accounts", (b"{}",)
            )
        raw, headers = self.request(self.path)
        self.assertEqual((raw, headers["X-Rill-Legacy"]), (b"{}", "1"))
        sealed = b"RILL2" + secrets.token_bytes(40)
        self.request(self.path, "PUT", sealed, 412, HTTP_IF_MATCH="changed")
        self.request(self.path, "PUT", sealed, 204, HTTP_IF_MATCH=headers["ETag"])
        body, fields = self.request(self.path)
        self.assertEqual(body, sealed)
        self.assertNotIn("X-Rill-Legacy", fields)
        self.assertNotIn(self.key.encode(), self.database.read_bytes())

    def test_loopback_startup_does_not_require_reverse_dns(self):
        with patch("socket.getfqdn", side_effect=AssertionError("unexpected DNS lookup")):
            with service.make_server(
                "127.0.0.1",
                0,
                self.app,
                server_class=service.WebServer,
                handler_class=service.LocalHandler,
            ) as server:
                self.assertGreater(server.server_port, 0)
                self.assertEqual(server.base_environ["SERVER_NAME"], "127.0.0.1")
                self.assertEqual(server.base_environ["SERVER_PORT"], str(server.server_port))

    def test_revision_notification_and_deletion(self):
        _, headers = self.request(
            self.path, "PUT", b"RILL2" + secrets.token_bytes(45), 204, HTTP_IF_NONE_MATCH="*"
        )
        tag = headers["ETag"]
        self.request(self.path, expected=304, HTTP_IF_NONE_MATCH=tag)
        self.assertEqual(self.request("/v1/spaces")[0], b"sample")
        with ThreadPoolExecutor(max_workers=1) as pool:
            waiting = pool.submit(
                self.request, "/v1/events/sample", expected=204, HTTP_IF_NONE_MATCH=tag
            )
            self.request(
                self.path, "PUT", b"RILL2" + secrets.token_bytes(45), 204, HTTP_IF_MATCH=tag
            )
            waiting.result(timeout=3)
        self.request("/v1/account", "DELETE", expected=204)
        self.request(self.path, expected=401)
        with closing(sqlite3.connect(self.database)) as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM spaces").fetchone()[0], 0)

    def test_static_shell_and_fixed_conversion(self):
        for path in service.ASSETS:
            _, fields = self.request(path)
            self.assertIn("frame-ancestors 'none'", fields["Content-Security-Policy"])
        self.request("/package-lock.json", expected=404)
        self.request("/", expected=400, QUERY_STRING="data")
        with patch.object(service.subprocess, "run") as run:
            self.request(
                "/v1/tools",
                "POST",
                b"{}",
                403,
                HTTP_X_RILL_TOOLS="1",
                HTTP_SEC_FETCH_SITE="cross-site",
            )
            run.assert_not_called()
            run.return_value.returncode = 0
            run.return_value.stdout = b"{}"
            self.request(
                "/v1/tools",
                "POST",
                b"{}",
                200,
                HTTP_X_RILL_TOOLS="1",
                HTTP_SEC_FETCH_SITE="same-origin",
            )
            self.assertEqual(run.call_args.args[0], ["/trusted/cli", "web-tools"])
            self.assertNotIn("RILL_SYNC_INVITE", run.call_args.kwargs["env"])

    def test_server_send_only_approved_peers_and_headers(self):
        for origin in [
            "http://example.test",
            "https://example.test/path",
            "https://user@example.test",
            "https://*.example.test",
        ]:
            with self.assertRaises(ValueError):
                service.permitted_origin(origin)
        payload = {"origin": self.origin, "method": "GET", "path": "/api", "headers": {}}
        with patch.object(service.http.client, "HTTPSConnection") as dial:
            self.request("/v1/send", "POST", json.dumps(payload).encode(), 403)
            for change, status in [
                ({"origin": self.origin + ".other"}, 403),
                ({"path": "//other"}, 400),
                ({"headers": {"host": "other"}}, 400),
                ({"method": "CONNECT"}, 400),
            ]:
                self.request(
                    "/v1/send",
                    "POST",
                    json.dumps({**payload, **change}).encode(),
                    status,
                    HTTP_SEC_FETCH_SITE="same-origin",
                )
            dial.assert_not_called()
