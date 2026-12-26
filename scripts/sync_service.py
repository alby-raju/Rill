"""Optional single-host Rill account service. Terminate HTTPS at a trusted reverse proxy."""

import argparse
import hashlib
import hmac
import os
import re
import secrets
import sqlite3
from contextlib import closing
from pathlib import Path
from wsgiref.simple_server import WSGIRequestHandler, make_server

LIMIT = 32 * 1024 * 1024


class LocalHandler(WSGIRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(20)

    def log_message(self, *args):
        pass  # Never log request paths, bodies or credentials.


def application(database, invite):
    if not re.fullmatch(r"[A-Za-z0-9_-]{24,256}", invite):
        raise ValueError("Set RILL_SYNC_INVITE to a random 24–256 character base64url token")
    with closing(sqlite3.connect(database)) as db:
        db.executescript("""
            CREATE TABLE IF NOT EXISTS accounts (account BLOB PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS spaces (
                account BLOB REFERENCES accounts ON DELETE CASCADE,
                space TEXT, tag TEXT, content BLOB, PRIMARY KEY(account, space));
            """)

    def serve(env, start):
        def reply(status, content=b"", tag=None):
            headers = [("Cache-Control", "no-store"), ("X-Content-Type-Options", "nosniff")]
            if tag:
                headers.append(("ETag", tag))
            if content:
                headers.append(("Content-Type", "application/octet-stream"))
            start(status, headers)
            return [content]

        token = re.fullmatch(r"Bearer ([A-Za-z0-9_-]{24,256})", env.get("HTTP_AUTHORIZATION", ""))
        if not token:
            return reply("401 Unauthorized")
        token = token.group(1).encode("ascii")
        path, method = env["PATH_INFO"], env["REQUEST_METHOD"]
        if env.get("QUERY_STRING") or env.get("HTTP_TRANSFER_ENCODING"):
            return reply("400 Bad Request")
        with closing(sqlite3.connect(database)) as db, db:
            db.execute("PRAGMA foreign_keys=ON")
            if path == "/v1/accounts" and method == "POST":
                if not hmac.compare_digest(token, invite.encode("ascii")):
                    return reply("403 Forbidden")
                key = secrets.token_urlsafe(32).encode("ascii")
                db.execute("INSERT INTO accounts VALUES (?)", (hashlib.sha256(key).digest(),))
                return reply("201 Created", key)
            account = hashlib.sha256(token).digest()
            if not db.execute("SELECT 1 FROM accounts WHERE account=?", (account,)).fetchone():
                return reply("401 Unauthorized")
            if path == "/v1/account":
                if method == "DELETE":
                    db.execute("DELETE FROM accounts WHERE account=?", (account,))
                elif method != "GET":
                    return reply("405 Method Not Allowed")
                return reply("204 No Content")
            route = re.fullmatch(r"/v1/spaces/([A-Za-z0-9_-]{1,64})", path)
            if not route:
                return reply("404 Not Found")
            identity = (account, route.group(1))
            if method == "GET":
                row = db.execute(
                    "SELECT tag, content FROM spaces WHERE account=? AND space=?", identity
                ).fetchone()
                if not row:
                    return reply("204 No Content")
                if row[0] == env.get("HTTP_IF_NONE_MATCH"):
                    return reply("304 Not Modified", tag=row[0])
                return reply("200 OK", row[1], row[0])
            if method != "PUT":
                return reply("405 Method Not Allowed")
            length = env.get("CONTENT_LENGTH", "")
            if not re.fullmatch(r"\d{1,8}", length) or not 0 < int(length) <= LIMIT:
                return reply("413 Payload Too Large")
            content = env["wsgi.input"].read(int(length))
            if len(content) != int(length):
                return reply("400 Bad Request")
            tag = '"' + secrets.token_hex(16) + '"'
            db.execute("BEGIN IMMEDIATE")
            row = db.execute(
                "SELECT tag FROM spaces WHERE account=? AND space=?", identity
            ).fetchone()
            if row:
                if env.get("HTTP_IF_MATCH") != row[0]:
                    return reply("412 Precondition Failed")
            elif env.get("HTTP_IF_NONE_MATCH") != "*":
                return reply("412 Precondition Failed")
            db.execute(
                "INSERT OR REPLACE INTO spaces VALUES (?, ?, ?, ?)", (*identity, tag, content)
            )
            return reply("204 No Content", tag=tag)

    return serve


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", required=True, type=Path)
    parser.add_argument("--port", type=int, default=18765)
    parser.add_argument("--ready-file", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    app = application(args.database, os.environ.pop("RILL_SYNC_INVITE", ""))
    with make_server("127.0.0.1", args.port, app, handler_class=LocalHandler) as server:
        endpoint = f"http://127.0.0.1:{server.server_port}"
        if args.ready_file:
            args.ready_file.write_text(endpoint)
        print(f"Listening on {endpoint}", flush=True)
        server.serve_forever()
