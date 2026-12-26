"""Exercise the loopback fixture's HEAD responses without opening a socket."""

import hashlib
import importlib.util
import io
import unittest
from http.client import parse_headers
from pathlib import Path


def load_fixture():
    path = Path(__file__).resolve().parents[1] / "http-fixture.py"
    spec = importlib.util.spec_from_file_location("http_fixture", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


fixture = load_fixture()


class HeadFixtureTests(unittest.TestCase):
    def head(self, *lengths, body=b""):
        headers = b"".join(b"Content-Length: " + value + b"\r\n" for value in lengths)
        handler = fixture.Handler.__new__(fixture.Handler)
        handler.rfile = io.BytesIO(b"HEAD /echo HTTP/1.0\r\n" + headers + b"\r\n" + body)
        handler.wfile = io.BytesIO()
        handler.handle_one_request()
        response = handler.wfile
        response.seek(0)
        status = int(response.readline().split()[1])
        fields = parse_headers(response)
        self.assertEqual(response.read(), b"")
        return status, fields

    def test_reports_canonical_length_and_digest_including_the_limit(self):
        for lengths, expected, body in (
            ((), "absent", b""),
            ((b"0",), "0", b""),
            ((b"0003",), "3", b"abc"),
            ((b"1048576",), "1048576", b"x" * 1048576),
        ):
            with self.subTest(lengths=lengths):
                status, fields = self.head(*lengths, body=body)
                self.assertEqual(status, 200)
                self.assertEqual(fields["X-Received-Length"], expected)
                self.assertEqual(fields["X-Received-Bytes"], hashlib.sha256(body).hexdigest())

    def test_rejects_malformed_non_ascii_and_duplicate_lengths(self):
        for lengths in (
            (b"",),
            (b"-1",),
            (b"+3",),
            (b"1_0",),
            (b"\xb2",),
            (b"0\r\n\t0",),
            (b"3", b"3"),
        ):
            with self.subTest(lengths=lengths):
                # Enough data for a permissive parser to accidentally accept +3 or 1_0.
                status, fields = self.head(*lengths, body=b"0123456789")
                self.assertEqual(status, 400)
                self.assertNotIn("X-Received-Length", fields)

    def test_rejects_truncated_body(self):
        status, fields = self.head(b"3", body=b"ab")
        self.assertEqual(status, 400)
        self.assertNotIn("X-Received-Length", fields)

    def test_rejects_length_above_one_mib(self):
        for length in (b"1048577", b"9" * 5000):
            with self.subTest(digits=len(length)):
                status, fields = self.head(length)
                self.assertEqual(status, 413)
                self.assertNotIn("X-Received-Length", fields)
