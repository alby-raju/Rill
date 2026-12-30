"""Verify reviewed cookie and JWT collection execution through MCP against disposable HTTPS."""

import argparse
import base64
import copy
import json
import os
import runpy
import subprocess
import tempfile
from collections import Counter
from pathlib import Path
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parent
mcp = runpy.run_path(str(SCRIPTS / "verify-mcp.py"))
auth = runpy.run_path(str(SCRIPTS / "agent-auth-fixture.py"))
check = mcp["check"]
PRIVATE = (auth["COOKIE_PREFIX"], auth["JWT_HEADER"].decode(), "sample-42", "/customers/")


def verify(cli):
    with tempfile.TemporaryDirectory(prefix="rill-mcp-auth-") as folder:
        with auth["fixture"]() as (service, origin, project):
            path = Path(folder) / "customers.json"
            original = json.dumps(project).encode()
            path.write_bytes(original)
            with mcp["session"](cli, path, private=PRIVATE) as client:
                tools = client.rpc("tools/list")["result"]["tools"]
                tool = next(item for item in tools if item["name"] == "preview_collection")
                inputs = tool["inputSchema"]
                check(
                    inputs["properties"]["cookies"]["type"] == "boolean"
                    and inputs["properties"]["cookieName"]["type"] == "string"
                    and not {"cookies", "cookieName"}.intersection(inputs["required"]),
                    "cookie sharing must be discoverable and opt-in",
                )
                targets = client.call("list_targets")
                verify_literal(client, project)
                check(not service.counts, "path discovery sent a request")
                staging = next(env for env in targets["environments"] if env["name"] == "Staging")
                groups = {item["name"]: item["id"] for item in targets["collections"]}
                receipts = {}
                for flow, name in auth["FLOWS"].items():
                    options = {"cookies": True} if flow == "cookie" else {}
                    selection = dict(collectionID=groups[name], environmentID=staging["id"])
                    receipts[flow] = verify_flow(client, service, origin, flow, selection, options)
            verify_terminal(cli, path, service, project, receipts)
            check(path.read_bytes() == original, "authenticated runs edited the saved project")
            verify_preflight(cli, path, service, project)
            verify_blank_customer(cli, path, service, origin, copy.deepcopy(project))
            verify_configured(cli, path, service, origin, copy.deepcopy(project))
            verify_query_key(cli, path, service, origin, copy.deepcopy(project))
            verify_repairs(cli, path, service, origin, copy.deepcopy(project))
            verify_path_inputs(cli, path, service, origin, copy.deepcopy(project))
            verify_failures(cli, path, service, origin, copy.deepcopy(project))
        with auth["fixture"]() as (service, origin, project):
            verify_diagnostics(cli, path, service, origin, project)


def verify_diagnostics(cli, path, service, origin, project):
    """Compare MCP evidence with independent receipt of two POSTs and one unanswered GET."""
    auth["configure_diagnostics"](project)
    service.mode = "diagnostics"
    original = json.dumps(project).encode()
    path.write_bytes(original)
    private = (
        *PRIVATE,
        *auth["DIAGNOSTIC_ENV"].values(),
        project["authProfiles"][0]["secretName"],
        "/staging/",
        r"\/staging\/",
    )
    staging = project["environments"][1]["id"]
    expected = Counter()
    with (
        patch.dict(os.environ, auth["DIAGNOSTIC_ENV"]),
        mcp["session"](cli, path, private=private) as client,
    ):
        client.call("list_targets")

        def run(preview, **selection):
            plan = client.call(preview, environmentID=staging, **selection)
            request, prompt = client.prompt(plan["nextTool"], plan["reviewID"], origin)
            check(service.counts == expected, "diagnostic request sent before approval")
            client.answer(prompt)
            result = client.tool_result(request, failed=True)
            limits = result["evidenceLimits"]
            check(
                result["attempts"] == 1
                and "credential provenance" in limits
                and "raw headers and bodies" in limits,
                "failed diagnostic must explain what another run can reveal",
            )
            return result["outcomes"]

        for flow, group in zip(auth["FLOWS"], project["collections"]):
            options = dict(cookies=True, cookieName="JSESSIONID") if flow == "cookie" else {}
            rows = run("preview_collection", collectionID=group["id"], **options)
            expected[(flow, "login", 401)] += 1
            login = rows[0]["finding"]
            check(
                service.counts == expected
                and [row["state"] for row in rows] == ["failed", "notRun", "notRun"]
                and login["status"] == 401
                and login["loginPrerequisite"] == "http2xx"
                and "environment" in login["summary"]
                and "do not establish the credential source" in login["summary"]
                and ("secret reference was resolved" in login["summary"]) == (flow == "jwt"),
                "a destination read must not imply a credential source",
            )

        (status,) = run("preview_request", requestID=project["requests"][-1]["id"])
        expected[("status", "lookup", None)] += 1
        finding = status["finding"]
        check(
            service.counts == expected
            and not service.handshake_failures
            and status["state"] == "failed"
            and finding["code"] == "outcomeUnknown"
            and finding.get("status") is None
            and "receipt and effects are unknown" in finding["summary"],
            "an unanswered GET must preserve uncertainty without retrying",
        )
    check(path.read_bytes() == original, "diagnostics edited the saved project")


def cookie_selection(project):
    return dict(
        collectionID=project["collections"][0]["id"],
        environmentID=project["environments"][1]["id"],
        cookies=True,
        cookieName="JSESSIONID",
    )


def receipt(result):
    return [
        (row["requestID"], row["state"], row["finding"].get("status")) for row in result["outcomes"]
    ]


def terminal_preview(cli, path, project, flow, group):
    environment = {"PATH": os.environ["PATH"], "HOME": str(path.parent)}
    command = [
        cli,
        "run-collection",
        group["id"],
        "--workspace",
        path,
        "--environment",
        project["environments"][1]["id"],
        "--json",
    ]
    if flow == "cookie":
        command.append("--cookies")
    preview = subprocess.run(
        [*command, "--dry-run"],
        cwd=path.parent,
        env=environment,
        timeout=15,
        check=True,
        capture_output=True,
    )
    mcp["redacted"](preview.stdout + preview.stderr, PRIVATE)
    plan = json.loads(preview.stdout)
    return command, environment, plan


def verify_preflight(cli, path, service, project):
    """A bad later read must block the first write and give comparable safe advice."""
    service.counts.clear()
    for code, advice in (
        ("missingInput", "required request input"),
        ("readTransport", "identity encoding"),
        ("contract", "linked API contract"),
    ):
        example = copy.deepcopy(project)
        lookup = example["requests"][1]
        if code == "readTransport":
            lookup["headers"] = [
                dict(id=auth["identifier"](), name="Accept-Encoding", value="gzip", enabled=True)
            ]
        else:
            link_contract(example, lookup)
            if code == "contract":
                lookup["url"] += "/unexpected"
                lookup["parameters"] = [
                    dict(id=auth["identifier"](), name="region", value="west", enabled=True)
                ]
        original = json.dumps(example).encode()
        path.write_bytes(original)
        _, _, plan = terminal_preview(cli, path, example, "cookie", example["collections"][0])
        check("planID" not in plan and plan["sendsRequests"] is False, "invalid terminal review")
        with mcp["session"](cli, path, private=PRIVATE) as client:
            issue = client.call("preview_collection", failed=True, **cookie_selection(example))
            check(issue["code"] == code, "wrong MCP preflight reason")
            reason = plan["planCheckUnavailable"]
            check(advice in reason, "missing terminal preflight advice")
            if code != "missingInput":
                check(reason == issue["message"], "review guidance differs between clients")
            else:
                check(issue["name"] == "region", "missing safe input name")
        check(not service.counts and path.read_bytes() == original, "preflight had effects")


def verify_terminal(cli, path, service, project, receipts):
    """Replay the same disposable workspace through the reviewed terminal adapter."""
    terminal_run = runpy.run_path(str(SCRIPTS / "verify-cli-team.py"))["terminal_run"]
    for flow, group in zip(auth["FLOWS"], project["collections"]):
        service.counts.clear()
        command, environment, plan = terminal_preview(cli, path, project, flow, group)
        check(not plan["sendsRequests"] and plan["baseSteps"] == 3, "terminal preview")
        command.extend(["--expect-plan", plan["planID"]])
        for approve in (False, True):
            result = terminal_run(command, path.parent, environment, approve, None)
            mcp["redacted"](result.stderr + result.stdout, PRIVATE)
            if approve:
                actual = json.loads(result.stdout)
                expected = Counter((flow, step, 200) for step in auth["STEPS"])
                check(result.returncode == 0 and actual["passed"], "terminal login failed")
                check(receipt(actual) == receipts[flow], "MCP and terminal verdicts differ")
                check(service.counts == expected, "unexpected terminal traffic")
            else:
                check(result.returncode == 2 and not service.counts, "declined terminal run sent")


def verify_literal(client, project):
    selected = cookie_selection(project)
    request_id = project["requests"][1]["id"]
    unsupported = dict(requestID=request_id, location="variable", name="customerId", value="42")
    error = client.call("preview_collection", failed=True, **selected, inputs=[unsupported])
    check(
        error["code"] == "inputUnavailable"
        and error["requestID"] == request_id
        and error["recovery"] == "inspectInputs"
        and isinstance(error["inputs"], list),
        "a literal path needs a recoverable input error",
    )
    expected = {row["id"] for row in project["requests"] if row["method"] == "GET"}
    for wrong_location in ("query", "path"):
        wrong = {**unsupported, "location": wrong_location}
        result = client.call("preview_collection", failed=True, **selected, inputs=[wrong])
        check(result["code"] == "inputUnavailable", "invented input accepted")
    for value, approve in (("42", False), ("4", True), ("42", True)):
        request = client.start("tools/call", name="check_path_value", arguments={"value": value})
        prompt = client.receive()
        client.check_form(prompt, "check_path_value")
        client.answer(prompt["id"], action="accept" if approve else "decline")
        result = client.tool_result(request, failed=not approve)
        if approve:
            matches = expected if value == "42" else set()
            check(set(result["matchingRequestIDs"]) == matches, "literal path equality")
        else:
            check("matchingRequestIDs" not in result, "refusal disclosed a path match")


def verify_blank_customer(cli, path, service, origin, project):
    """Exercise the same four missing bindings as the independent client trials."""
    auth["parameterize"](project, value="")
    original = json.dumps(project).encode()
    path.write_bytes(original)
    service.counts.clear()
    with mcp["session"](cli, path, private=PRIVATE) as client:
        listing = client.call("list_targets")
        fields = listing["inputs"]
        check(
            len(fields) == 4
            and all(
                row["name"] == "customerId"
                and row["location"] == "path"
                and row["configured"] is False
                and "value" not in row
                for row in fields
            ),
            "expected four unset public path inputs",
        )
        for index, collection in enumerate(project["collections"]):
            selection = dict(
                collectionID=collection["id"], environmentID=project["environments"][1]["id"]
            )
            if index == 0:
                selection.update(cookies=True, cookieName="JSESSIONID")
            targets = [
                row["id"]
                for row in listing["requests"]
                if row["collectionID"] == collection["id"] and row["method"] == "GET"
            ]
            repairs = []
            before = service.counts.copy()
            for request_id in targets:
                options = dict(selection, inputs=repairs) if repairs else selection
                error = client.call("preview_collection", failed=True, **options)
                binding = dict(requestID=request_id, location="path", name="customerId")
                check(
                    error["code"] == "missingInput"
                    and error["recovery"] == "provideInput"
                    and binding.items() <= error.items(),
                    "the next missing customer field must be identified before login",
                )
                repairs.append(dict(binding, value="42"))
            ticket = client.review("preview_collection", **selection, inputs=repairs)
            request, prompt = client.prompt("run_collection", ticket, origin)
            check(service.counts == before, "a partially repaired collection started early")
            client.answer(prompt)
            result = client.tool_result(request)
            check(result["passed"] and result["attempts"] == 3, "customer repair failed")
            missing = client.call("preview_collection", failed=True, **selection)
            check(missing["requestID"] == targets[0], "one-run input persisted to next preview")
    check("traffic PASS" in service.summary(), "missing or extra authenticated calls")
    check(path.read_bytes() == original, "one-run repairs modified the project")


def verify_configured(cli, path, service, origin, project):
    auth["parameterize"](project)
    original = json.dumps(project).encode()
    path.write_bytes(original)
    selected = cookie_selection(project)
    all_ids = {row["id"] for row in project["requests"] if row["method"] == "GET"}
    selected_ids = {row["id"] for row in project["requests"][1:3]}

    def configured(response):
        values = [row for row in response["inputs"] if row["name"] == "customerId"]
        check(
            all(
                row["location"] == "path" and row["configured"] is True and "value" not in row
                for row in values
            ),
            "input discovery should identify a configured path without exposing the value",
        )
        return {row["requestID"] for row in values}

    with mcp["session"](cli, path, private=PRIVATE) as client:
        check(configured(client.call("list_targets")) == all_ids, "missing configured inputs")
        routes = service.routes
        for customer in ("84", "42"):
            service.routes = {
                (method, route.replace("/42", "/" + customer)): step
                for (method, route), step in routes.items()
            }
            service.counts.clear()
            inputs = [
                dict(requestID=request_id, location="path", name="customerId", value=customer)
                for request_id in sorted(selected_ids)
            ]
            options = dict(selected, inputs=inputs) if customer == "84" else selected
            preview = client.call("preview_collection", **options)
            check(
                configured(preview["plan"]) == selected_ids, "incomplete or unrelated plan inputs"
            )
            request, prompt = client.prompt("run_collection", preview["reviewID"], origin)
            check(not service.counts, "a configured input sent before approval")
            client.answer(prompt)
            check(client.tool_result(request)["passed"], "configured target did not run")
            expected = Counter(("cookie", step, 200) for step in auth["STEPS"])
            check(service.counts == expected, "a one-run override selected the wrong customer")
    service.routes = routes
    check(path.read_bytes() == original, "configured value changed on disk")


def link_contract(project, lookup):
    # A known requirement on a later operation must prevent an earlier write.
    params = [
        {"name": name, "in": place, "required": True, "schema": {"type": "string"}}
        for name, place in (("region", "query"), ("JSESSIONID", "cookie"))
    ]
    route = "/customers/42"
    operation = {"parameters": params, "responses": {"200": {"description": "OK"}}}
    source = dict(
        openapi="3.0.3",
        info={"title": "Staging", "version": "1"},
        paths={route: {"get": operation}},
    )
    identifier = auth["identifier"]()
    snapshot = base64.b64encode(json.dumps(source).encode()).decode()
    project["apiDefinitions"] = [
        dict(
            id=identifier, title="Staging", version="1", location="customer.json", snapshot=snapshot
        )
    ]
    lookup["apiLink"] = dict(
        sourceID=identifier, operationKey="GET " + route, checkContract=True, baseline="e30="
    )


def verify_query_key(cli, path, service, origin, project):
    service.counts.clear()
    lookup = project["requests"][1]
    # Ordinary-looking names are protected because of their role in this profile.
    profile = dict(
        id=auth["identifier"](),
        name="Synthetic API key",
        username="",
        secretName="",
        kind="API key",
        apiKeyLocation="Query",
        apiKeyName="appId",
        credentialVariable="profileValue",
    )
    project["authProfiles"] = [profile]
    lookup["authProfileID"] = profile["id"]
    selection = cookie_selection(project)
    for value in (None, "", "private-query-marker"):
        if value is not None:
            row = dict(
                id=auth["identifier"](),
                name=profile["credentialVariable"],
                value=value,
                enabled=True,
                isMasked=True,
            )
            project["environments"][1]["variables"] = [
                project["environments"][1]["variables"][0],
                row,
            ]
        path.write_text(json.dumps(project), encoding="utf-8")
        with mcp["session"](cli, path, private=PRIVATE) as client:
            if not value:
                error = client.call("preview_collection", failed=True, **selection)
                check(error["recovery"] == "configureCredentials", "missing query credential")
                continue
            attempt = dict(
                requestID=lookup["id"], location="query", name="APPID", value="untrusted"
            )
            refused = client.call("preview_collection", failed=True, **selection, inputs=[attempt])
            check(refused["code"] == "input", "query credential override accepted")
            ticket = client.review("preview_collection", **selection)
            request, prompt = client.prompt("run_collection", ticket, origin)
            check(not service.counts, "missing query credential allowed an earlier login")
            route = ("GET", "/staging/cookie/customers/42")
            destination = ("GET", route[1] + "?appId=" + value)
            service.routes[destination] = service.routes.pop(route)
            client.answer(prompt)
            check(client.tool_result(request)["passed"], "query key was not applied")
            service.routes[route] = service.routes.pop(destination)
    check(service.counts == Counter(("cookie", step, 200) for step in auth["STEPS"]), "key flow")


def verify_repairs(cli, path, service, origin, project):
    service.counts.clear()
    lookup, orders = project["requests"][1:3]
    lookup["url"] = "{{base_url}}/cookie/customers/:id"
    orders["url"] = "{{base_url}}/cookie/customers/{{customer}}/orders"
    link_contract(project, lookup)
    route = ("GET", "/staging/cookie/customers/42")
    destination = ("GET", route[1] + "?region=private-query-marker")
    service.routes[destination] = service.routes.pop(route)
    selection = cookie_selection(project)
    original = json.dumps(project).encode()
    path.write_bytes(original)
    with mcp["session"](cli, path, private=PRIVATE) as client:
        repairs = []
        for step, location, name, value in (
            (lookup, "path", "id", "42"),
            (lookup, "query", "region", "private-query-marker"),
            (orders, "variable", "customer", "42"),
        ):
            args = dict(selection, inputs=repairs) if repairs else selection
            failure = client.call("preview_collection", failed=True, **args)
            field = dict(requestID=step["id"], location=location, name=name)
            required = dict(field, code="missingInput", recovery="provideInput")
            check(required.items() <= failure.items(), f"unsafe or missing hint for {location}")
            repairs.append(dict(field, value=value))

        for invalid in (
            dict(repairs[0], requestID=project["requests"][3]["id"]),
            dict(repairs[1], name="Authorization"),
            dict(repairs[1], value="{{customer}}"),
            dict(repairs[2], name="base_url"),
            repairs[0],
        ):
            result = client.call(
                "preview_collection", failed=True, **selection, inputs=[*repairs, invalid]
            )
            check(result["code"] == "input", "unexpected or unsafe override accepted")
        ticket = client.review("preview_collection", **selection, inputs=repairs)
        request, prompt = client.prompt("run_collection", ticket, origin)
        check(not service.counts, "a later missing input allowed an earlier write")
        client.answer(prompt)
        result = client.tool_result(request)
        check(result["passed"], "one-use repairs failed")
        missing = client.call("preview_collection", failed=True, **selection)
        check(missing["name"] == "id", "an override leaked into the next review")
    check(service.counts == Counter(("cookie", step, 200) for step in auth["STEPS"]), "bad target")
    service.routes[route] = service.routes.pop(destination)
    check(path.read_bytes() == original, "a temporary input changed saved data")


def verify_path_inputs(cli, path, service, origin, project):
    service.counts.clear()
    selection = cookie_selection(project)
    lookup = project["requests"][1]
    lookup["url"] = "{{base_url}}/cookie/customers/{{ customerId }}"
    env = project["environments"][1]
    env["variables"].append(
        dict(id=auth["identifier"](), name="customerId", value="", enabled=True)
    )
    project["selectedEnvironmentID"] = env["id"]
    original = json.dumps(project).encode()
    path.write_bytes(original)
    with mcp["session"](cli, path, private=PRIVATE) as client:
        field = dict(requestID=lookup["id"], location="variable", name="customerId")
        check(
            dict(field, configured=False) in client.call("list_targets")["inputs"],
            "a blank path variable must be discoverable and marked unconfigured",
        )
        missing = client.call("preview_collection", failed=True, **selection)
        check(
            dict(field, code="missingInput", recovery="provideInput").items() <= missing.items(),
            "a blank path segment should prompt for the declared variable",
        )
        ticket = client.review("preview_collection", **selection, inputs=[dict(field, value="42")])
        request, prompt = client.prompt("run_collection", ticket, origin)
        check(not service.counts, "blank customer allowed an early login")
        client.answer(prompt)
        check(client.tool_result(request)["passed"], "spaced placeholder could not be repaired")
    check(service.counts == Counter(("cookie", step, 200) for step in auth["STEPS"]), "wrong ID")
    check(path.read_bytes() == original, "repair changed the saved variable")

    service.counts.clear()
    lookup["url"] = "{{base_url}}/cookie/customers/:account"
    for enabled in (False, True):
        lookup["pathParameters"] = [
            dict(id=auth["identifier"](), name="account", value="", enabled=enabled, isMasked=True)
        ]
        path.write_text(json.dumps(project), encoding="utf-8")
        with mcp["session"](cli, path, private=PRIVATE) as client:
            inputs = client.call("list_targets")["inputs"]
            check(not any(row["name"] == "account" for row in inputs), "masked input listed")
            error = client.call("preview_collection", failed=True, **selection)
            check(
                error["recovery"] == "configureCredentials" and "name" not in error,
                "masked path must require local repair",
            )
        check(not service.counts, "masked path sent traffic")


def verify_failures(cli, path, service, origin, project):
    service.counts.clear()
    selection = cookie_selection(project)
    env = project["environments"][1]
    login, lookup = project["requests"][:2]
    uid = auth["identifier"]
    env["variables"].append(dict(id=uid(), name="empty", value="", enabled=True))
    env["variables"].append(
        dict(id=uid(), name="reserved", value="42", enabled=True, isMasked=True)
    )
    lookup["authProfileID"] = uid()
    project["authProfiles"] = [
        dict(
            id=lookup["authProfileID"],
            name="Test",
            kind="Bearer token",
            username="",
            secretName="",
            credentialVariable="empty",
            apiKeyName="",
            apiKeyLocation="Header",
        )
    ]
    path.write_text(json.dumps(project), encoding="utf-8")
    with mcp["session"](cli, path, private=PRIVATE) as client:
        empty = client.call("preview_collection", failed=True, **selection)
        check(empty["recovery"] == "configureCredentials", "empty credential not identified")
    del lookup["authProfileID"]
    lookup["url"] = "{{base_url}}/cookie/customers/{{reserved}}"
    lookup["parameters"] = [
        dict(id=uid(), name="zone", value="hidden", enabled=True, isMasked=True)
    ]
    del login["tlsProfileID"]
    path.write_text(json.dumps(project), encoding="utf-8")
    with mcp["session"](cli, path, private=PRIVATE) as client:
        for place, field in (("variable", "reserved"), ("query", "zone")):
            inputs = [dict(requestID=lookup["id"], location=place, name=field, value="public")]
            masked = client.call("preview_collection", failed=True, **selection, inputs=inputs)
            check(masked["code"] == "input", "masked override accepted")
        ticket = client.review("preview_request", requestID=login["id"], environmentID=env["id"])
        request, prompt = client.prompt("execute_request", ticket, origin)
        client.answer(prompt)
        failed = client.tool_result(request, failed=True)
        outcome = failed["outcomes"][0]
        check(
            outcome.get("tlsFailure") == "serverTrust" and outcome.get("guidance"),
            "untrusted certificate lost its diagnosis",
        )
    check(not service.counts, "invalid credentials or untrusted TLS reached the HTTP service")


def verify_flow(client, service, origin, flow, selection, options):
    def run(mode, settings, *, approved=True, failed=False):
        service.mode = mode
        service.counts.clear()
        preview = client.call("preview_collection", **selection, **settings)
        check(preview["sendsRequests"] is False, "preview should never dispatch")
        if settings.get("cookies") or flow == "jwt":
            mode_name = "cookie" if flow == "cookie" else "bearer"
            check(mode_name in preview["summary"].lower(), "session policy absent from review")
        ticket = preview["reviewID"]
        request, prompt = client.prompt("run_collection", ticket, origin)
        check(not service.counts, "a login was attempted before consent")
        client.answer(prompt, action="accept" if approved else "decline")
        result = client.tool_result(request, failed=failed)
        replay = client.call("run_collection", reviewID=ticket, failed=True)
        check(replay["code"] == "expired", "replay did not consume the review")
        return result

    denied = run("success", options, approved=False, failed=True)
    check(denied["code"] == "denied" and not service.counts, "declined login sent traffic")

    # Exercise fresh, rejected and incomplete logins on the same MCP connection. A previous
    # login must never supply a stale session to later steps or to a subsequent run.
    for mode in ("success", "denied", "missing", "success"):
        result = run(mode, options, failed=mode != "success")
        expected = Counter({(flow, "login", 401 if mode == "denied" else 200): 1})
        if mode == "success":
            expected.update([(flow, "lookup", 200), (flow, "orders", 200)])
        check(service.counts == expected, f"{flow} {mode} sent incorrect traffic")
        check(
            result["kind"] == "rill.run-result" and result["passed"] == (mode == "success"),
            f"{flow} {mode} lost the collection verdict",
        )
        states = [row["state"] for row in result["outcomes"]]
        expected_states = ["passed"] * 3 if mode == "success" else ["failed", "notRun", "notRun"]
        check(states == expected_states, "missing or incorrect downstream session states")
        if mode != "success":
            login = result["outcomes"][0]["finding"]
            check(result["attempts"] == 1, "a failed login must count as one attempt")
            if mode == "denied":
                check(
                    login["status"] == 401
                    and login["code"] == "statusMismatch"
                    and login["loginPrerequisite"] == "http2xx"
                    and bool(result.get("evidenceLimits")),
                    "a rejected login must preserve its HTTP status failure",
                )
            else:
                check(
                    login["status"] == 200
                    and login["code"] == "failedCheck"
                    and login["loginPrerequisite"]
                    == ("sessionCookie" if flow == "cookie" else "bearerToken")
                    and ("cookie" if flow == "cookie" else "bearer") in login["summary"].lower(),
                    "a missing credential needs specific evidence even when login returns 200",
                )

    if flow == "cookie":
        named = run("success", dict(cookies=True, cookieName="JSESSIONID"))
        check(named["passed"], "named login cookie was not used")
        run("success", dict(cookies=True, cookieName="OtherSession"), failed=True)
        check(service.counts == Counter({(flow, "login", 200): 1}), "wrong cookie accepted")
        run("success", {}, failed=True)
        check(
            service.counts == Counter({(flow, "login", 200): 1, (flow, "lookup", 401): 1}),
            "cookies crossed a run or were shared without explicit opt-in",
        )
    return receipt(result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True, type=auth["project_fixture"]["executable"])
    verify(parser.parse_args().cli)
    print("Rill MCP and CLI login, isolation, redaction, one-run inputs and trust checks passed")


if __name__ == "__main__":
    main()
