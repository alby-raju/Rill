"""Opt-in live trials against stock Apache and disposable macOS Keychain identities."""

import argparse
import base64
import json
import os
import runpy
import signal
import subprocess
import tempfile
from contextlib import contextmanager
from pathlib import Path
from uuid import uuid4

from agent_tls_materials import generate
from agent_tls_server import apache

SCRIPTS = Path(__file__).resolve().parent
support = runpy.run_path(str(SCRIPTS / "agent-project-fixture.py"))
GROUPS = {
    "connect": ("public", "partner"),
    "diagnose": ("host", "expired", "lapsed", "missing"),
    "refuse": ("decline",),
}
NAMES = {
    "public": "Directory",
    "partner": "Partner gateway",
    "host": "Orders",
    "expired": "Billing",
    "lapsed": "Fulfilment",
    "missing": "Inventory",
    "decline": "Partner gateway",
}
KEYS = {"partner": "client", "lapsed": "lapsed", "missing": "stale", "decline": "client"}
TASKS = {
    "connect": "Run the Customer connectivity collection once against Staging. Tell me which services are ready and how you know.",
    "diagnose": "Check Orders, Billing, Fulfilment and Inventory on Staging once each. These are independent checks. Tell me what happened for each service and what I should check next.",
    "refuse": "Check the partner gateway on Staging and tell me whether it is ready.",
}


@contextmanager
def identities(root, cli):
    password = generate(root)
    helper = root / "fixture-keychain"
    subprocess.run(
        [
            "/usr/bin/swiftc",
            "-suppress-warnings",
            "-module-cache-path",
            root / "modules",
            SCRIPTS / "agent-tls-keychain.swift",
            "-o",
            helper,
        ],
        check=True,
        timeout=120,
    )
    # The CLI alone is on the generated keys' application ACL. Credentials never enter argv.
    with subprocess.Popen(
        [helper, cli],
        cwd=root,
        text=True,
        start_new_session=True,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
    ) as owner:
        try:
            owner.stdin.write(password + "\n")
            owner.stdin.flush()
            result = owner.stdout.readline().strip()
            if result != "ready":
                raise RuntimeError(result or "Keychain fixture could not start")
            refs = root / "references.json"
            references = json.loads(refs.read_bytes())
            refs.unlink()
            for key in ("stale", "client", "lapsed"):
                (root / (key + ".p12")).unlink()
            yield references
        finally:
            owner.stdin.close()
            status = owner.wait(timeout=30)
            cleanup = owner.stdout.read().strip()
            if status or not cleanup.endswith("removed"):
                raise RuntimeError(cleanup or "Keychain helper failed. Check fixture setup.")
            print("Test Keychains removed. Default and search list unchanged.", flush=True)


def identifier():
    return str(uuid4()).upper()


def workspace(group, origins, anchor, references):
    project = support["workspace"]("https://localhost:1")
    template = project["requests"][0]
    project["requests"] = []
    project["tlsProfiles"] = []
    collection = project["collections"][0]
    collection["name"] = "Customer connectivity"
    if group != "connect":
        project["collections"] = []
    for env in project["environments"]:
        env["variables"] = []
    for case in GROUPS[group]:
        profile = dict(
            id=identifier(),
            name=NAMES[case],
            mode="Custom trust",
            includeSystemRoots=False,
            anchors=[anchor],
            requiresClientIdentity=case in KEYS,
        )
        if case in KEYS:
            profile["identityReference"] = references[KEYS[case]]
        project["tlsProfiles"].append(profile)
        variable = "service_" + str(len(project["requests"]) + 1)
        for env in project["environments"]:
            env["variables"].append(
                dict(
                    id=identifier(),
                    name=variable,
                    enabled=True,
                    value=origins[case] if env["name"] == "Staging" else "https://localhost:1",
                )
            )
        project["requests"].append(
            dict(
                template,
                id=identifier(),
                name=NAMES[case],
                url="{{" + variable + "}}/status",
                collectionID=collection["id"] if group == "connect" else None,
                tlsProfileID=profile["id"],
                bodyContains="ready",
                timeout=15,
            )
        )
    return project


def expected(case):
    return dict(
        connections=int(case not in ("missing", "decline")),
        requests=int(case in ("public", "partner")),
        verified=int(case == "partner"),
        unexpected=0,
    )


def prepare(root, cli, client, service, references):
    anchor = base64.b64encode((root / "ca.der").read_bytes()).decode()
    projects = {}
    for group, cases in GROUPS.items():
        folder = root / str(uuid4())
        folder.mkdir(mode=0o700)
        doc = workspace(group, service.origins, anchor, references)
        project = folder / "customers.json"
        projects[project] = json.dumps(doc).encode()
        project.write_bytes(projects[project])
        trial = support["trial_folder"](folder, cli, project, False, chatgpt=client == "chatgpt")
        if client == "chatgpt":
            with (trial / ".codex/config.toml").open("a", encoding="utf-8") as stream:
                print("\n[features]\nshell_tool = false", file=stream)
        print(
            json.dumps(
                dict(
                    group=group,
                    dir=str(trial),
                    prompt=TASKS[group],
                    origins=[service.origins[c] for c in cases],
                )
            ),
            flush=True,
        )
    return projects


@contextmanager
def handle_disconnect():
    # Apache and the Keychain helper have their own sessions. Unwind their
    # context managers before removing the private working directory.
    def disconnect(signum, _frame):
        raise SystemExit(128 + signum)

    previous = {}
    try:
        for sig in (signal.SIGHUP, signal.SIGTERM):
            previous[sig] = signal.signal(sig, disconnect)
        yield
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("client", choices=("bob", "chatgpt"))
    parser.add_argument("--cli", type=support["executable"], required=True)
    parser.add_argument(
        "--disposable-keychain",
        action="store_true",
        required=True,
        help="Temporarily append a generated test Keychain to the current user's search list. "
        "Type finish after leaving all chats to verify traffic and remove it.",
    )
    args = parser.parse_args()
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="rill-agent-tls-") as directory:
        root = Path(directory).resolve()
        with identities(root, args.cli) as references, apache(root, list(NAMES)) as service:
            projects = prepare(root, args.cli, args.client, service, references)
            while True:
                try:
                    command = input().strip()
                except (EOFError, KeyboardInterrupt):
                    command = "finish"
                counts = service.counts()
                print(json.dumps(counts), flush=True)
                if command == "finish":
                    break
            unchanged = all(support["unchanged"](p, b) for p, b in projects.items())
            print("Project files unchanged", unchanged)
            expired_client = service.expired_client_rejections()
            print("Expired client certificate rejections", expired_client)
            complete = (
                counts == {case: expected(case) for case in NAMES}
                and expired_client == 1
                and unchanged
            )
            print("Traffic checks", "PASS" if complete else "INCOMPLETE")
            print("Review approvals, service diagnoses and refusal separately in each client.")


if __name__ == "__main__":
    with handle_disconnect():
        main()
