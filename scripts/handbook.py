"""Render the GitHub handbook from the versioned source used by Help and Ask Rill."""

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs"
SOURCE = ROOT / "Sources/Rill/Resources/Help.json"
GITHUB = "https://github.com/alby-raju/Rill"
HEADER = "<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->"
# Short link text only. Help.json owns the topic list, order, chapters and headings.
LABELS = {
    "welcome": "First request",
    "install": "Installation",
    "basics": "API basics",
    "changes": "What changed",
    "workspace": "Workspaces",
    "collection": "Collections",
    "sidebar": "Move or copy",
    "saving": "Recover edits",
    "import": "Postman import",
    "export": "Export",
    "backup": "Backups",
    "request": "Build a request",
    "headers": "Headers",
    "payload": "JSON",
    "checks": "Checks and captures",
    "environment": "Variables",
    "auth": "Authentication",
    "oauth": "OAuth",
    "tls": "Certificates",
    "response": "Responses",
    "history": "Compare replies",
    "cookies": "Cookies",
    "ask-rill": "Help and actions",
    "apple": "Apple Intelligence",
    "bob": "IBM Bob",
    "chat-history": "Chat history",
    "mcp": "Connect a client",
    "mcp-bob": "IBM Bob Shell",
    "mcp-desktop": "ChatGPT desktop",
    "mcp-approvals": "Approvals",
    "mcp-workflows": "Use cases",
    "mcp-troubleshooting": "Troubleshooting",
    "runner": "Run a collection",
    "reports": "Export results",
    "mocks": "Local mocks",
    "api": "API definitions",
    "graphql": "GraphQL",
    "streams": "Live streams",
    "grpc": "gRPC",
    "brokers": "Message brokers",
    "sync": "Account sync",
    "sharing": "Files and Git",
    "cli": "Install the CLI",
    "cli-run": "Preview a run",
    "web": "Rill Web",
    "accessibility": "Shortcuts",
    "release": "Updates",
    "license": "License",
    "contact": "Contact and feedback",
}
CONTROLS = (
    "Send sample request",
    "Quick actions",
    "Restart sample",
    "Test collection with Ask Rill",
    "Use GraphQL JSON POST",
    "API Definitions and Tools",
    "Local Mocks",
    "New project",
    "Add route",
    "Copy URL",
    "AI agents",
    "AI settings",
    "Use IBM Bob",
    "Edit message",
    "Sessions and testing",
    "Contact & feedback",
    "Try 201",
    "Use 200",
    "View reply",
    "Open Library",
    "New workspace…",
    "New request",
    "Blank request",
    "New Collection",
    "Retry Saving",
    "Apply Import",
    "Export Masked",
    "Add header",
    "Format JSON",
    "Workspace tools",
    "New environment",
    "Authentication and Secrets",
    "Read in Rill Help",
    "Create and switch",
    "Apply change",
    "Approve & Run",
    "Collection Runner",
    "Export results",
    "Run selected targets",
    "Copy Rill version",
    "About Rill",
    "Checks",
    "Preview",
    "Headers",
    "Body",
    "Workflow",
    "Send",
)
CONTROL_PATTERN = re.compile(r"(?<!\w)(?:" + "|".join(map(re.escape, CONTROLS)) + r")(?!\w)")
# Put each figure after the procedure. Keep it optional for readers following along on a phone.
IMAGES = {
    "welcome": (
        "home-returning",
        "Find the sample in an existing workspace",
        "Home shows Open Library at the top and Send sample request beside Quick actions.",
    ),
    "collection": (
        "collection-dark",
        "Review the requests in a collection",
        "Store API lists two requests under its shared authentication settings.",
    ),
    "sidebar": (
        "sidebar-selection",
        "Check your selection before moving requests",
        "Three requests are selected in the sidebar. The selection count appears at the bottom.",
    ),
    "request": (
        "request-templates-dark",
        "Choose a template or a blank request",
        "New request offers REST, JSON, bearer token and GraphQL templates and a Blank request button.",
    ),
    "checks": (
        "sample-passing-light",
        "Compare expected and actual status",
        "The sample expects 200. The response confirms HTTP 200 and one passing check.",
    ),
    "environment": (
        "environment-editor",
        "Check which environment is active",
        "Local development is active and defines base_url and api_version.",
    ),
    "ask-rill": (
        "agent-chat",
        "Find the chat controls",
        "Ask Rill opens over the current request with a message field and an Attach JSON button.",
    ),
    "bob": (
        "ai-bob",
        "Find the Bob Shell and key fields",
        "AI agents settings with IBM Bob setup, executable picker and activation button.",
    ),
    "runner": (
        "collection-runner",
        "Check the Collection menu before starting",
        "Run and compare shows All requests selected. Choose a specific collection to limit the run.",
    ),
    "graphql": (
        "graphql",
        "Locate the GraphQL switch and editors",
        "Use GraphQL JSON POST is off above the Query and Variables editors. Turn it on to send the query.",
    ),
    "web": (
        "rill-web-narrow",
        "See the phone layout",
        "Rill Web shows the request editor above the response on a narrow screen.",
    ),
}
MORE = {
    "Start here": "[Mac walkthrough](../WORKBENCH-TOOLS.md#send-a-first-request) · [Release notes](../../CHANGELOG.md)",
    "Organize work": "[Import formats and limits](../DESKTOP-EXCHANGE.md) · [Workbench](../WORKBENCH-TOOLS.md)",
    "Send and inspect": "[Request editor](../WORKBENCH-TOOLS.md) · [Authentication and certificates](../DESKTOP-EXCHANGE.md)",
    "Ask Rill": "[Conversation examples and privacy](../ASK-RILL.md)",
    "MCP": "[Configuration and integration](../CLI-AGENTS.md#connect-a-local-mcp-client) · [More examples](../CLI-AGENTS.md#mcp-use-cases)",
    "Test and automate": "[Local Mocks](../LOCAL-MOCKS.md) · [Investigate a run](../RUN-INVESTIGATION.md)",
    "Protocols": "[Protocol support and limits](../FEATURES.md)",
    "Share and connect": "[Terminal](../CLI.md) · [Account Sync](../ACCOUNT-SYNC.md) · [Web](../WEB.md)",
    "Help and support": "[Support](../../SUPPORT.md) · [Security](../../SECURITY.md) · [License](../../LICENSE)",
}
CONTACT = (
    f"[Report a bug]({GITHUB}/issues/new?template=bug_report.yml) · "
    f"[Suggest a feature]({GITHUB}/issues/new?template=feature_request.yml) · "
    f"[Ask a question]({GITHUB}/discussions/categories/q-a)\n\n"
    f"[Request a private conversation using a public form]({GITHUB}/issues/new?template=contact.yml) · "
    f"[Report a vulnerability privately]({GITHUB}/security/advisories/new)"
)


def slug(title):
    return re.sub(r"[^\w -]", "", title.lower()).replace(" ", "-")


def render():
    topics = json.loads(SOURCE.read_text())
    pages = {}
    by_id = {item["id"]: item for item in topics}
    if len(by_id) != len(topics) or {item["category"] for item in topics} != set(MORE):
        raise ValueError("Duplicate Help ID or unknown category")

    def link(item, base="", label=None):
        file = slug(item["category"]) + ".md"
        return f"[{label or item['title']}]({base}{file}#{slug(item['title'])})"

    home = [
        HEADER,
        "# Rill handbook",
        "[Download and install](../README.md#install-rill-on-mac) · [Visual tour](../README.md#build-and-organize-requests) · "
        "[Detailed guides](#more-detail) · [Troubleshooting](../SUPPORT.md) · [What changed](../CHANGELOG.md)",
        "## Choose a task",
        "**New to Rill?** [Send a sample on your Mac](guide/start-here.md#send-your-first-request), "
        "[try the Terminal walkthrough](CLI.md) or [open Rill Web](WEB.md). "
        "The Mac and Terminal examples run locally without an API account.",
        "**Already have requests?** [Preview an import](DESKTOP-EXCHANGE.md#commands-and-archive-imports), "
        "[set up a server](DESKTOP-EXCHANGE.md#variables-and-paths) or [run a saved collection](WORKBENCH-TOOLS.md#run-a-saved-collection).",
        "**Working from a coding agent?** [Connect Rill over MCP](guide/mcp.md), "
        "[check the connection offline](CLI-AGENTS.md#verify-the-connection-offline) or [try a workflow](CLI-AGENTS.md#mcp-use-cases).",
        f"## All {len(topics)} Help topics",
        "Choose a chapter for the full walkthrough or jump straight to a topic. "
        "On your Mac, open **Help → Rill Offline Help** to search the guide without a connection.",
    ]
    table = ["| Chapter | Jump to a topic |", "| --- | --- |"]
    for category, references in MORE.items():
        group = [item for item in topics if item["category"] == category]
        file = slug(category) + ".md"
        links = " · ".join(link(item, "guide/", LABELS.get(item["id"])) for item in group)
        table.append(f"| **[{category}](guide/{file})** | {links} |")
        contents = " · ".join(link(item, label=LABELS.get(item["id"])) for item in group)
        page = [
            HEADER,
            f"# {category}",
            "[← Handbook](../README.md) · " + references,
            contents,
        ]
        for row in group:
            page.extend(["## " + row["title"], row["body"]])
            if row["id"] == "contact":
                page.append(CONTACT)
            if row["id"] in ("install", "release"):
                page.append(
                    f"[Official releases and checksums]({GITHUB}/releases) · [Verify a download](../RELEASE.md#verify-a-download)"
                )
            steps = []
            for index, step in enumerate(row["steps"], 1):
                # Keep the selectable client settings in Help intact when rendering Markdown.
                if row["id"] in ("mcp-bob", "mcp-desktop") and "\n\n" in step:
                    instruction, config = step.split("\n\n", 1)
                    language = "json" if row["id"] == "mcp-bob" else "toml"
                    block = "\n".join("   " + line for line in config.splitlines())
                    steps.append(f"{index}. {instruction}\n\n   ```{language}\n{block}\n   ```\n")
                    continue
                step = CONTROL_PATTERN.sub(r"**\g<0>**", step)
                for example in [
                    '{"name":"Sandbox"}',
                    '{"name":"Ada"}',
                    '{"ok":true}',
                    "application/json",
                    "Content-Type",
                ]:
                    step = step.replace(example, f"`{example}`")
                step = re.sub(
                    r"(?<!\w)(GET /health|/health|\{\{base_url\}\}/health|\$\.(?:ok|status)|base_url)(?!\w)",
                    r"`\1`",
                    step,
                )
                step = re.sub(
                    r"(?<!\w)(/Applications/Rill.app/Contents/Helpers/rill install|\./bin/rill install|command -v bob|rill (?:doctor|--version|help run|preflight \./collection.json|run \./collection.json --dry-run --show-origins))",
                    r"`\1`",
                    step,
                )
                steps.append(f"{index}. {step}")
            page.append("\n".join(steps))
            if row.get("note"):
                page.append("> [!NOTE]\n> " + row["note"])
            if row["id"] in IMAGES:
                asset, caption, alt = IMAGES[row["id"]]
                src = f"../images/{asset}.png"
                page.append(
                    f"<details>\n<summary>Screenshot · {caption}</summary>\n\n[![{alt}]({src})]({src})\n\n</details>"
                )
            if row.get("prompt"):
                page.append("**Example for the chat preview**　“" + row["prompt"] + "”")
            page.append("**Related**　" + " · ".join(link(by_id[key]) for key in row["related"]))
        page.extend(
            ["---", "[Back to chapter links](#" + slug(category) + ") · [All topics](../README.md)"]
        )
        pages[DOCS / "guide" / file] = "\n\n".join(page) + "\n"
    home.extend(
        [
            "\n".join(table),
            "## More detail",
            "| I need to… | Guides and reference |\n"
            "| --- | --- |\n"
            "| Work in the Mac app | [Request editor and runner](WORKBENCH-TOOLS.md) · [Imports and credentials](DESKTOP-EXCHANGE.md) · [Local mock servers](LOCAL-MOCKS.md) · [Ask Rill](ASK-RILL.md) |\n"
            "| Work in Terminal | [Walkthrough](CLI.md) · [All commands](CLI-REFERENCE.md) · [HTTP requests](CLI-REQUESTS.md) · [HTTPie integration](TERMINAL-INTEGRATION.md) |\n"
            "| Connect an MCP client | [IBM Bob Shell](CLI-AGENTS.md#ibm-bob-shell) · [ChatGPT desktop](CLI-AGENTS.md#chatgpt-desktop-with-a-local-codex-project) · [Review an action](CLI-AGENTS.md#review-an-action) |\n"
            "| Automate tests | [Collection files](CLI-COLLECTIONS.md) · [Select requests](CLI-SELECTION.md) · [Compare reports](RUN-INVESTIGATION.md) · [Verify locally](../verification/README.md) |\n"
            "| Configure secure connections | [Mac authentication](DESKTOP-EXCHANGE.md#add-authentication) · [CLI OAuth](CLI-OAUTH.md) · [TLS diagnostics](CLI-TLS-DIAGNOSTICS.md) |\n"
            "| Move an existing project | [Review a migration](PROJECT-REVIEW.md) · [Postman scripts](COMPATIBILITY.md) · [Supported operations](SCRIPT-SUBSET.md) · [HTTPie coverage](HTTPIE-COVERAGE.md) |\n"
            "| Work across devices | [Browser setup](WEB.md) · [Account sync](ACCOUNT-SYNC.md) · [Folder sync](DESKTOP-EXCHANGE.md#manual-folder-sync) |\n"
            "| Check support for a feature | [Features and limits](FEATURES.md) · [Test evidence](ACCEPTANCE.md) · [Roadmap](../ROADMAP.md) |",
            "## Find help in the app",
            "Choose **Help → Rill Offline Help** and search for a topic. In **Ask Rill** (⇧⌘J), "
            "choose **Local tools** for reviews and recent results or [enable the chat preview](ASK-RILL.md#enable-the-chat-preview). "
            "For a problem with the app, [find a fix or contact the maintainer](../SUPPORT.md).",
            "<picture>\n"
            '  <source media="(prefers-color-scheme: dark)" srcset="images/offline-guide-dark.png">\n'
            '  <img src="images/offline-guide.png" alt="Rill Help shows a search field, a chapter list and the four steps for the sample request.">\n'
            "</picture>",
            "Using [Rill 1.0.0](../README.md#download-rill-100)? [Set up a local health check by hand](WORKBENCH-TOOLS.md#set-up-a-mock-by-hand).",
            "## Project and contributor guides",
            "[Contributing](../CONTRIBUTING.md) · [Architecture](ARCHITECTURE.md) · [Testing](TESTING.md) · "
            "[Performance](PERFORMANCE.md) · [Dependencies](DEPENDENCIES.md) · [Releases](RELEASE.md) · "
            "[Security](../SECURITY.md) · [License](../LICENSE)",
        ]
    )
    pages[DOCS / "README.md"] = "\n\n".join(home) + "\n"
    return pages


def check_handbook():
    for path, text in render().items():
        if not path.exists() or path.read_text() != text:
            raise ValueError(f"Refresh {path.name} using python3 scripts/handbook.py")


if __name__ == "__main__":
    for path, text in render().items():
        path.parent.mkdir(exist_ok=True)
        path.write_text(text)
        print(path.relative_to(ROOT))
