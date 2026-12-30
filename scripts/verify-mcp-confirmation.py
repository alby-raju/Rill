"""Opt-in real deadlines and interactive macOS confirmation checks on a disposable project."""

import argparse
import json
import runpy
import tempfile
import time
from pathlib import Path
from uuid import uuid4

mcp = runpy.run_path(str(Path(__file__).with_name("verify-mcp.py")))
check = mcp["check"]


def denial(result, expected):
    check(
        result["code"] == "denied"
        and result["recovery"] == "stop"
        and result["confirmation"] == expected,
        f"Expected {expected}, got {result.get('confirmation', 'no decision category')}",
    )


def form_timeout(client, project, origin, calls):
    """Use a simulated form host, keeping the production deadline and late-answer path."""
    client.timeout = 135
    ticket = client.review(
        "preview_request",
        requestID=project["requests"][0]["id"],
        environmentID=project["environments"][1]["id"],
    )
    request, question = client.prompt("execute_request", ticket, origin)
    start = time.monotonic()
    print("Waiting for Rill's two-minute form deadline.", flush=True)
    denial(client.tool_result(request, failed=True), "timedOut")
    elapsed = time.monotonic() - start
    check(119 <= elapsed <= 135, "unexpected confirmation deadline")
    client.answer(question)
    check(client.rpc("ping")["result"] == {}, "late form response interrupted session")
    replay = client.call("execute_request", reviewID=ticket, failed=True)
    check(replay["code"] == "expired" and not calls, "late decision revived a run")
    print(f"Expired after {elapsed:.1f}s. Late answer and replay sent nothing.")


def native(client, project, origin, calls, path, original):
    """Only the operator at the unlocked Mac can answer the native dialogs."""
    client.timeout = 75

    def step(number, title, instruction):
        check(path.read_bytes() == original, "unexpected change to the test project")
        print(f"\n  {number} of 4    {title}\n\n  {instruction}\n", flush=True)
        input("  Press Return in Terminal when ready to open the dialog. ")

    print("Rill confirmation check on a disposable project. No passwords needed.")
    print("Each dialog closes after one minute. Read each instruction before opening it.")
    step(
        1,
        "Compare saved paths offline",
        "Leave the box unchecked. Press Return in the dialog to choose Cancel.",
    )
    denial(client.call("check_path_value", value="42", failed=True), "dismissed")
    check(not calls, "path comparison sent traffic")
    print("Default dismissal shared no matches.", flush=True)

    preview = client.call(
        "preview_draft",
        name="Customer check",
        method="GET",
        url=origin + mcp["LOOKUP"],
        expectedStatus=200,
    )
    step(
        2,
        "Send this request once",
        f"Check the box for one GET to {origin} and click Send once.",
    )
    result = client.call("execute_request", reviewID=preview["reviewID"])
    check(
        result["passed"] and result["attempts"] == 1 and calls == [mcp["LOOKUP"]],
        "expected one approved GET",
    )
    print("One successful GET. The project is still unchanged.", flush=True)

    step(
        3,
        "Save this request locally",
        "Leave the box unchecked and click Save request. Rill should decline the save.",
    )
    args = dict(draftID=preview["draftID"], collectionID=project["collections"][0]["id"])
    denial(client.call("save_draft", **args, failed=True), "declined")
    check(client.call("save_draft", **args, failed=True)["code"] == "expired", "save replay")
    print("Unchecked save declined. No change or repeated send.", flush=True)

    step(
        4,
        "Delete this mock",
        "Do nothing in this dialog. Let it close by itself after one minute.",
    )
    start = time.monotonic()
    target = project["mockProjects"][0]["id"]
    result = client.call("delete_mock", mockID=target, failed=True)
    elapsed = time.monotonic() - start
    denial(result, "timedOut")
    check(59 <= elapsed <= 75, "unexpected Mac timeout")
    check(client.call("list_mocks")["mocks"][0]["mockID"] == target, "mock removed")
    check(calls == [mcp["LOOKUP"]], "unapproved traffic")
    print(f"Mac deadline after {elapsed:.1f}s. Mock preserved.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True, type=Path)
    parser.add_argument("--native", action="store_true", help="Ask a person to review Mac dialogs")
    args = parser.parse_args()
    cli = args.cli.resolve(strict=True)
    with tempfile.TemporaryDirectory() as folder, mcp["fixture"]() as (origin, calls, _):
        project = mcp["native_workspace"](origin)
        project["mockProjects"] = [
            dict(id=str(uuid4()).upper(), name="Disposable customer mock", port=0, routes=[])
        ]
        path = Path(folder) / "customers.json"
        original = json.dumps(project).encode()
        path.write_bytes(original)
        with mcp["session"](cli, path, forms=not args.native, native=True) as client:
            if args.native:
                native(client, project, origin, calls, path, original)
            else:
                form_timeout(client, project, origin, calls)
        check(path.read_bytes() == original, "test workspace changed")
        print("Project unchanged.")


if __name__ == "__main__":
    main()
