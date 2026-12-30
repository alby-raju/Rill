"""Opt-in five-minute expiry control with a simulated MCP client and no clock overrides."""

import argparse
import json
import runpy
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
mcp = runpy.run_path(str(HERE / "verify-mcp.py"))
check = mcp["check"]


def verify(cli):
    with tempfile.TemporaryDirectory() as folder, mcp["fixture"]() as (origin, calls, _):
        workspace = runpy.run_path(str(HERE / "agent-project-fixture.py"))["workspace"](origin)
        project = Path(folder) / "customers.json"
        project.write_text(json.dumps(workspace))
        with mcp["session"](cli, project) as client:
            selection = dict(
                requestID=workspace["requests"][0]["id"],
                environmentID=workspace["environments"][1]["id"],
            )
            unused, pending = [client.call("preview_request", **selection) for _ in range(2)]
            start = time.monotonic()
            check(all(x["expiresInSeconds"] == 300 for x in (unused, pending)), "unexpected TTL")
            print("Waiting for the production five-minute deadline", flush=True)
            # Open the form while valid. Return a simulated decision within the form's
            # timeout but beyond the review's lifetime. No live client is involved.
            time.sleep(265)
            run, form = client.prompt("execute_request", pending["reviewID"], origin)
            time.sleep(max(0, start + 302 - time.monotonic()))
            client.answer(form)
            late = client.tool_result(run, failed=True)
            expired = client.call("execute_request", reviewID=unused["reviewID"], failed=True)
            for result in (late, expired):
                check(
                    result["code"] == "expired" and result["recovery"] == "previewAgain",
                    "expired review did not require a fresh preview",
                )
            check(not calls, "expired approval dispatched traffic")
            check(client.call("list_targets")["sendsRequests"] is False, "server not responsive")
            print(
                f"Expired before execution and during confirmation after {time.monotonic() - start:.1f}s. Zero requests."
            )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True, type=Path)
    verify(parser.parse_args().cli.resolve(strict=True))
