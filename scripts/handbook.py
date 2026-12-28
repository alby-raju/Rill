"""Render the GitHub handbook from the versioned source used by Help and Ask Rill."""

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs"
SOURCE = ROOT / "Sources/Rill/Resources/Help.json"
GITHUB = "https://github.com/alby-raju/Rill"
HEADER = "<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->"
# Keep the front page short. Every chapter has its own complete list of topics.
SHORTCUTS = {
    "Start here": {"install": "Install", "welcome": "First request", "changes": "What changed"},
    "Organize work": {
        "workspace": "Workspaces",
        "collection": "Collections",
        "import": "Postman import",
    },
    "Send and inspect": {
        "request": "Build a request",
        "auth": "Sign in",
        "response": "Read a response",
    },
    "Ask Rill": {"ask-rill": "Chat examples", "apple": "Apple Intelligence", "bob": "IBM Bob"},
    "Test and automate": {"checks": "Checks", "runner": "Run a collection", "mocks": "Local mocks"},
    "Protocols": {"graphql": "GraphQL", "streams": "Streams", "grpc": "gRPC", "brokers": "Brokers"},
    "Share and connect": {"sync": "Sync", "cli": "Install the CLI", "web": "Rill Web"},
    "Help and support": {
        "accessibility": "Shortcuts",
        "license": "License",
        "contact": "Contact forms",
    },
}
CONTROLS = (
    "Send sample request",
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
    "Local Mocks",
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
IMAGES = {
    "welcome": ("welcome-light", "Home with the sample request and shortcuts"),
    "sidebar": ("sidebar-selection", "The selection menu for three requests in the sidebar"),
    "environment": ("environment-editor", "Environment editor with variable names and values"),
    "ask-rill": ("agent-chat", "Ask Rill floating over a sample request"),
    "bob": ("ai-bob", "IBM Bob setup and activation controls"),
    "web": ("rill-web-narrow", "The web workbench in a narrow browser"),
}
MORE = {
    "Start here": "[Mac walkthrough](../wiki/Workbench-Quick-Start.md) · [Release notes](../../CHANGELOG.md)",
    "Organize work": "[Import formats and limits](../DESKTOP-EXCHANGE.md) · [Workbench](../WORKBENCH-TOOLS.md)",
    "Send and inspect": "[Request editor](../WORKBENCH-TOOLS.md) · [Authentication and certificates](../DESKTOP-EXCHANGE.md)",
    "Ask Rill": "[Conversation examples and privacy](../ASK-RILL.md)",
    "Test and automate": "[Local Mocks](../wiki/Local-Mocks.md) · [Investigate a run](../RUN-INVESTIGATION.md)",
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
        "Try a real request on your Mac, organize a project or automate a test. "
        "In the app, open **Help → Rill Offline Help** to use this guide without a connection.",
        "**[Start with a sample](guide/start-here.md)** · [Ask Rill](guide/ask-rill.md) · "
        "[Terminal walkthrough](CLI.md) · [Contact & feedback](guide/help-and-support.md#contact--feedback)",
        "> [!NOTE]\n> This guide follows **Rill 1.1.0**. "
        "Using [1.0.0](https://github.com/alby-raju/Rill/releases/tag/v1.0.0)? "
        "[Create a local API by hand](wiki/Workbench-Quick-Start.md#create-a-local-api) for the same exercise.",
        "![Rill Help showing the first request, four numbered steps and an Ask Rill shortcut](images/offline-guide.png)",
        "## Choose a task",
    ]
    table = ["| Browse a chapter | Jump to a task |", "| --- | --- |"]
    for category, references in MORE.items():
        group = [item for item in topics if item["category"] == category]
        file = slug(category) + ".md"
        links = " · ".join(
            link(by_id[key], "guide/", label) for key, label in SHORTCUTS[category].items()
        )
        table.append(f"| **[{category}](guide/{file})** | {links} |")
        contents = "\n".join("- " + link(item) for item in group)
        page = [
            HEADER,
            "[← Rill handbook](../README.md)",
            f"# {category}",
            f"<details>\n<summary>Browse all {len(group)} topics in this chapter</summary>\n\n{contents}\n\n</details>",
        ]
        for row in group:
            page.extend(["## " + row["title"], row["body"]])
            if row["id"] in IMAGES:
                asset, alt = IMAGES[row["id"]]
                page.append(f"![{alt}](../images/{asset}.png)")
            if row["id"] == "contact":
                page.append(CONTACT)
            if row["id"] in ("install", "release"):
                page.append(f"[Official releases and checksums]({GITHUB}/releases)")
            steps = []
            for index, step in enumerate(row["steps"], 1):
                step = CONTROL_PATTERN.sub(r"**\g<0>**", step)
                for example in ['{"name":"Sandbox"}', "application/json", "Content-Type"]:
                    step = step.replace(example, f"`{example}`")
                step = re.sub(
                    r"(?<!\w)(GET /health|/health|\{\{base\}\}/health|\$\.ok)(?!\w)", r"`\1`", step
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
            if row.get("prompt"):
                page.append("**Try in Ask Rill**　“" + row["prompt"] + "”")
            page.append("**Related**　" + " · ".join(link(by_id[key]) for key in row["related"]))
        page.extend(["---", "[All topics](../README.md) · " + references])
        pages[DOCS / "guide" / file] = "\n\n".join(page) + "\n"
    home.extend(
        [
            "\n".join(table),
            "## More detail",
            "- [Mac app](WORKBENCH-TOOLS.md) · [Imports and credentials](DESKTOP-EXCHANGE.md) · [Ask Rill](ASK-RILL.md)\n"
            "- [CLI reference](CLI-REFERENCE.md) · [Run a collection](CLI-COLLECTIONS.md) · [Investigate a failure](RUN-INVESTIGATION.md)\n"
            "- [Web workbench](WEB.md) · [Feature limits](FEATURES.md) · [Feedback and support](../SUPPORT.md)",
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
