// Runs only against isolated browser profiles, temporary account storage and loopback services.
import { createServer } from "node:http";
import { randomBytes } from "node:crypto";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { createRequire } from "node:module";
import { mkdir, mkdtemp, rm, readFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import assert from "node:assert/strict";

const { chromium, webkit, firefox } = createRequire(
    new URL("../web/package.json", import.meta.url),
)("playwright");
const root = await mkdtemp(join(tmpdir(), "rill-web-test-"));
const invite = randomBytes(28).toString("base64url");
const args = [
    "-u",
    "scripts/sync_service.py",
    "--port",
    "0",
    "--database",
    join(root, "test.sqlite"),
];
if (process.argv[2]) args.push("--tools", resolve(process.argv[2]));
function waitForSyncServer(child) {
    return new Promise((resolve, reject) => {
        let output = "";
        const timer = setTimeout(
            () => fail(new Error("Timed out waiting for the sync server")),
            30000,
        );
        function cleanup() {
            clearTimeout(timer);
            child.off("exit", exited);
            child.off("error", fail);
            child.stdout.off("data", read);
            child.stdout.off("error", fail);
        }
        function fail(error) {
            cleanup();
            reject(error);
        }
        function exited(code, signal) {
            fail(
                new Error(
                    `Sync server exited during startup (${signal ?? code})`,
                ),
            );
        }
        function read(chunk) {
            output += chunk;
            if (!output.includes("\n")) return;
            const match = /^Listening on (http:\/\/127\.0\.0\.1:\d+)\r?\n/.exec(
                output,
            );
            if (!match)
                return fail(
                    new Error("Unexpected sync server startup message"),
                );
            cleanup();
            resolve(match[1]);
        }
        child.once("error", fail);
        child.once("exit", exited);
        child.stdout.once("error", fail);
        child.stdout.on("data", read);
    });
}
let service;
let finishLater;
const delayedResponse = new Promise((resolve) => (finishLater = resolve));
const echo = createServer(async (req, res) => {
    res.setHeader("Access-Control-Allow-Origin", "*");
    res.setHeader("Access-Control-Allow-Headers", "content-type,authorization");
    res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
    if (req.method === "OPTIONS") {
        res.writeHead(204);
        res.end();
        return;
    }
    let body = "";
    for await (const chunk of req) body += chunk;
    if (req.url === "/delayed") await delayedResponse;
    if (req.url === "/target-error") res.statusCode = 403;
    res.setHeader("Content-Type", "application/json");
    if (req.url.startsWith("/workbench-gql"))
        res.end(
            JSON.stringify(
                (await import("./web-workbench.mjs")).workbenchSchema,
            ),
        );
    else if (req.url === "/model")
        res.end(
            JSON.stringify({
                method: "GET",
                url: origin + "/from-ai",
                name: "Generated",
            }),
        );
    else
        res.end(
            JSON.stringify({
                method: req.method,
                url: req.url,
                body,
                authenticated: Boolean(req.headers.authorization),
            }),
        );
});
let browser, origin;
const profiles = [];
try {
    echo.listen(0, "127.0.0.1");
    await once(echo, "listening");
    origin = "http://127.0.0.1:" + echo.address().port;
    args.push("--allow-origin", origin);
    // Match AccountSyncTests on macOS. Resolve neither Homebrew shims nor
    // personal Python packages when starting the loopback service.
    const python =
        process.platform === "darwin" ? "/usr/bin/python3" : "python3";
    service = spawn(python, ["-I", ...args], {
        env: {
            HOME: root,
            TMPDIR: root,
            PATH: process.env.PATH,
            RILL_SYNC_INVITE: invite,
        },
        stdio: ["ignore", "pipe", "inherit"],
    });
    const url = await waitForSyncServer(service);
    const engine = process.env.RILL_BROWSER || "chromium";
    if (engine !== "firefox")
        browser = await { chromium, webkit }[engine].launch({ headless: true });
    const errors = [];
    async function open(width) {
        const viewport = { width, height: 825 };
        // Exercise service-worker recovery in a normal, isolated Firefox profile.
        // Private browsing restricts offline persistence in some builds.
        let page;
        if (engine === "firefox") {
            const directory = await mkdtemp(join(root, "profile-"));
            // On macOS Firefox also opens its application support directory
            // even with an explicit profile. Keep it inside this test run.
            let env;
            if (process.platform === "darwin") {
                const home = await mkdtemp(join(root, "firefox-home-"));
                for (const folder of [
                    "Library/Application Support",
                    "Library/Caches",
                    "Downloads",
                ])
                    await mkdir(join(home, folder), { recursive: true });
                env = { ...process.env, HOME: home, CFFIXED_USER_HOME: home };
            }
            const context = await firefox.launchPersistentContext(directory, {
                viewport,
                headless: true,
                env,
            });
            profiles.push(context);
            page = context.pages()[0] || (await context.newPage());
        } else page = await browser.newPage({ viewport });
        page.setDefaultTimeout(12500);
        page.on("pageerror", (e) => errors.push(e.message));
        page.on("console", (msg) => {
            if (msg.type() === "error") console.warn(msg.text().slice(0, 170));
        });
        page.on("dialog", (d) => d.accept());
        await page.goto(url);
        await page
            .getByText("Space & environments", { exact: false })
            .first()
            .waitFor({ state: "attached" });
        return page;
    }
    const a = await open(1440);
    const button = (page, name) =>
        page.getByRole("button", { name, exact: true }).first();
    const click = (page, name) => button(page, name).click();
    const input = (page, label) =>
        page.getByLabel(label, { exact: true }).first();
    const confirm = (page, name) =>
        page
            .locator("dialog")
            .getByRole("button", { name, exact: true })
            .click();
    const shot = async (page, name) => {
        if (process.env.RILL_SHOTS)
            await page.screenshot({
                path: join(process.env.RILL_SHOTS, name + ".png"),
            });
    };
    await click(a, "New request");
    await input(a, "Request name").fill("Browser example");
    await input(a, "URL or description").fill(origin + "/items/:id");
    await click(a, "Path");
    await input(a, "Name").fill("record");
    await input(a, "Name").blur();
    assert.equal(
        await input(a, "URL or description").inputValue(),
        origin + "/items/:record",
    );
    await input(a, "Value").fill("a b");
    await click(a, "Params");
    await click(a, "＋ Add field");
    await input(a, "Name").fill("type");
    await input(a, "Value").fill("fixture");
    await click(a, "Send");
    const response = input(a, "Response copy");
    await a
        .locator('[data-sender="browser"][data-finding="unchecked"]')
        .waitFor();
    await response.waitFor();
    assert.equal(
        JSON.parse(await response.inputValue()).url,
        "/items/a%20b?type=fixture",
    );
    await click(a, "Find & replace");
    await input(a, "Search").fill("(fixture)");
    await input(a, "Replacement").fill("changed-$1");
    await input(a, "Regular expression").check();
    await confirm(a, "Replace all");
    await a.locator("dialog").waitFor({ state: "hidden" });
    assert.match(await response.inputValue(), /changed-fixture/);
    const responseTab = (name) => click(a.locator("#response"), name);
    const activeTabs = () =>
        a.locator("#editor .subtabs .active").allTextContents();
    await responseTab("Headers");
    await a.locator("#new").click();
    await input(a, "Request name").fill("Delayed example");
    await input(a, "URL or description").fill(origin + "/delayed");
    await click(a, "Send");
    await click(a, "Browser example");
    assert.deepEqual(await activeTabs(), ["Body", "Body"]);
    await responseTab("Headers");
    finishLater();
    await button(a, "Send").waitFor();
    assert.deepEqual(await activeTabs(), ["Body", "Headers"]);
    await click(a, "Delayed example");
    assert.deepEqual(await activeTabs(), ["Body", "Body"]);
    assert.equal(JSON.parse(await response.inputValue()).url, "/delayed");
    await click(a, "Params");
    await responseTab("Headers");
    await click(a, "Close Delayed example");
    assert.deepEqual(await activeTabs(), ["Body", "Body"]);
    console.log("PASS tab reset and background response isolation");
    await click(a, "Body");
    await input(a, "Method").fill("POST");
    await input(a, "Body type").selectOption("Form fields");
    await click(a, "＋ Add field");
    await input(a, "Name").fill("q");
    await input(a, "Value").fill("round trip");
    await input(a, "Body type").selectOption("Multipart");
    assert.equal(await input(a, "Value").inputValue(), "round trip");
    await input(a, "Body type").selectOption("Form fields");
    await responseTab("Headers");
    await click(a, "Send");
    await a.waitForFunction(() =>
        document
            .querySelector('[aria-label="Response copy"]')
            ?.value.includes("q=round+trip"),
    );
    await click(a, "Save");
    await confirm(a, "Save");
    await shot(a, "desktop");
    await click(a, "Sync");
    await input(a, "Invitation or account key").fill(invite);
    await confirm(a, "Create with invitation");
    const key = await a.locator("dialog pre").textContent();
    assert.match(key, /^[a-zA-Z0-9_-]{43}$/);
    await confirm(a, "I saved my key");
    await confirm(a, "Review changes");
    await input(a, "Keep saved edits in sync").check();
    await confirm(a, "Publish saved items");
    await a.locator("dialog").waitFor({ state: "hidden" });
    const db = await readFile(join(root, "test.sqlite"));
    assert(!db.includes("Browser example"));
    assert(!db.includes(key));
    assert(db.includes("RILL2"));
    const b = await open(390);
    await click(b, "Sync");
    await input(b, "Invitation or account key").fill(key);
    await confirm(b, "Sign in");
    await confirm(b, "Review changes");
    await input(b, "Keep saved edits in sync").check();
    await confirm(b, "Use server copy");
    await click(b, "Toggle library");
    await click(b, "Browser example");
    await shot(b, "mobile");
    assert(
        await b.evaluate(
            () => document.documentElement.scrollWidth <= innerWidth,
        ),
    );
    await input(b, "Request name").fill("Edited from mobile");
    await a
        .locator("#library")
        .getByText("Edited from mobile", { exact: false })
        .waitFor();
    console.log(
        "PASS browser requests, multipart switch, encrypted account, live mobile edit",
    );
    await click(b, "Settings");
    await input(
        b,
        "Use server sending for approved targets in this tab",
    ).check();
    await confirm(b, "Save settings");
    const [sent] = await Promise.all([
        b.waitForResponse(
            (res) =>
                res.url() === url + "/v1/send" &&
                res.request().method() === "POST",
        ),
        click(b, "Send"),
    ]);
    assert.equal(sent.status(), 200);
    await input(b, "Response copy").waitFor();
    const relay = JSON.parse(await input(b, "Response copy").inputValue());
    assert.equal(relay.body, "q=round+trip");
    assert.equal(relay.authenticated, false);
    await b
        .locator('[data-sender="relay"][data-finding="unchecked"]')
        .waitFor();
    // The sync service itself is outside the echo relay's exact allowlist.
    // The rejection belongs to the relay, not to the target.
    await click(b, "Toggle library");
    await b.locator("#new").click();
    await input(b, "URL or description").fill(url + "/not-allowed");
    await click(b, "Send");
    await b
        .locator('[data-sender="relay"][data-finding="noResponse"]')
        .waitFor();
    assert.equal(await input(b, "Response copy").count(), 0);
    await input(b, "URL or description").fill(origin + "/target-error");
    await click(b, "Send");
    await b
        .locator('[data-sender="relay"][data-finding="unchecked"]')
        .waitFor();
    await b.locator("#response strong").filter({ hasText: "403" }).waitFor();
    const observed = await open(1280);
    let relays = 0;
    observed.on("request", (request) => {
        if (request.url() === url + "/v1/send") relays++;
    });
    await click(observed, "New request");
    await input(observed, "URL or description").fill(origin + "/target-error");
    await click(observed, "Send");
    await observed
        .locator('[data-sender="browser"][data-finding="unchecked"]')
        .waitFor();
    await observed
        .locator("#response strong")
        .filter({ hasText: "403" })
        .waitFor();
    await observed.context().setOffline(true);
    await click(observed, "Send");
    await observed
        .locator('[data-sender="browser"][data-finding="outcomeUnknown"]')
        .waitFor();
    await observed.getByText("Earlier response", { exact: true }).waitFor();
    assert.equal(relays, 0);
    await observed.close();
    console.log(
        "PASS direct failure, rejected relay and observed target status stay distinct",
    );
    console.log(
        "PASS approved server sending without forwarding account credentials",
    );
    if (process.argv[2]) {
        await click(a, "Import");
        await input(a, "Format").selectOption("command");
        await input(a, "File or clipboard content").fill(
            "curl '" + origin + "/from-curl'",
        );
        await confirm(a, "Preview");
        await confirm(a, "Apply reviewed data");
        await a.locator("dialog").waitFor({ state: "hidden" });
        assert.equal(
            await input(a, "URL or description").inputValue(),
            origin + "/from-curl",
        );
        await click(a, "Send");
        await response.waitFor();
        await input(a, "JSONPath or XPath").fill("$.url");
        await click(a, "Filter");
        await a.waitForFunction(() =>
            document
                .querySelector('[aria-label="Response copy"]')
                ?.value.trim()
                .startsWith('"'),
        );
        assert.equal(JSON.parse(await response.inputValue()), "/from-curl");
        await click(a, "Export");
        await confirm(a, "Prepare export");
        await a.locator("dialog input[type=checkbox]").first().waitFor();
        await confirm(a, "Prepare export");
        await a.waitForFunction(() =>
            document.querySelector("dialog textarea").value.includes("httpie"),
        );
        await confirm(a, "Close");
        console.log("PASS command, response filter and HTTPie exchange");
        const { verifyExchange } = await import("./web-exchange.mjs");
        await verifyExchange(await open(1360), origin);
        const { verifyWorkbench } = await import("./web-workbench.mjs");
        await verifyWorkbench(await open(1360), origin);
    }
    const c = await open(1360);
    await click(c, "New space");
    await input(c, "Name").fill("Destination");
    await confirm(c, "Continue");
    await c.locator("#spaces").selectOption("0");
    await click(c, "Defaults");
    await click(c, "New collection");
    await input(c, "Name").fill("Fixtures");
    await confirm(c, "Continue");
    await c
        .locator("#editor")
        .getByRole("button", { name: "New request", exact: true })
        .click();
    await input(c, "URL or description").fill("{{root");
    await click(c, "Define root…");
    await input(c, "Variable value").fill(origin);
    await confirm(c, "Define");
    assert.equal(await input(c, "URL or description").inputValue(), "{{root}}");
    await click(c, "Save");
    await confirm(c, "Save");
    await c.locator("#library").getByText("Fixtures", { exact: false }).click();
    await click(c, "Move to space…");
    await confirm(c, "Move collection");
    await c.locator("dialog").waitFor({ state: "hidden" });
    await c.locator("#spaces").selectOption("1");
    await c
        .locator("#library")
        .getByText("Untitled request", { exact: false })
        .click();
    assert.equal(await input(c, "URL or description").inputValue(), "{{root}}");
    await c.locator("#new").click();
    await c
        .locator("#library")
        .getByText("Space & environments", { exact: false })
        .first()
        .click();
    await click(c, "Clear all drafts");
    assert.equal(await c.locator("#library .request").count(), 1);
    console.log(
        "PASS path rename, quick variable definition, collection move and draft clearing",
    );
    // Finish each response even after cancellation to exercise the ownership
    // guard independently of the browser's network cancellation behavior.
    async function delaySync(label, path, method, body = null) {
        const control = button(c, label);
        await control.evaluate(
            (node, expected) => {
                const fetch = window.fetch;
                window.fetch = (url, options) => {
                    window.fetch = fetch;
                    if (
                        url !== expected.path ||
                        options.method !== expected.method
                    )
                        throw Error("Unexpected sync operation");
                    return new Promise((resolve) => {
                        window.finishSync = () => {
                            resolve(
                                new Response(expected.body, {
                                    status: expected.body ? 201 : 204,
                                }),
                            );
                            return options.signal?.aborted;
                        };
                    });
                };
                const start = node.onclick;
                node.onclick = () => (window.pendingSync = start());
            },
            { path, method, body },
        );
        await control.click();
        assert(await control.isDisabled());
    }
    async function finishDismissed() {
        assert(
            await c.evaluate(async () => {
                const cancelled = window.finishSync();
                await window.pendingSync;
                delete window.finishSync;
                delete window.pendingSync;
                return cancelled;
            }),
        );
        assert.equal(await c.locator("#problem").textContent(), "");
    }
    const keyLabel = "Invitation or account key";
    await click(c, "Sync");
    await input(c, keyLabel).fill(key);
    await delaySync("Sign in", "/v1/account", "GET");
    await c.keyboard.press("Escape");
    await click(c, "Sync");
    await finishDismissed();
    assert.equal(await c.locator("#title").textContent(), "Sync");
    assert.equal(await c.locator("#status").textContent(), "Saved locally");
    await input(c, keyLabel).fill(invite);
    await delaySync("Create with invitation", "/v1/accounts", "POST", key);
    await confirm(c, "Close");
    await click(c, "Sync");
    await input(c, keyLabel).fill(key);
    await confirm(c, "List spaces");
    await confirm(c, "default");
    await confirm(c, "Sign in");
    await button(c, "Review changes").waitFor();
    await finishDismissed();
    assert.equal(await c.locator("#title").textContent(), "Account · default");
    await delaySync("Delete remote account", "/v1/account", "DELETE");
    await confirm(c, "Close");
    await c.locator("#spaces").selectOption("0");
    await click(c, "Sync");
    await input(c, "Remote space").fill("other");
    await input(c, keyLabel).fill(key);
    await confirm(c, "Sign in");
    await button(c, "Review changes").waitFor();
    await finishDismissed();
    assert.equal(await c.locator("#title").textContent(), "Account · other");
    await confirm(c, "Sign out");
    await c.close();
    console.log(
        "PASS dismissed sign-in, account creation and cross-workspace deletion",
    );
    await click(a, "Settings");
    await input(a, "Loopback model URL").fill(origin + "/model");
    await confirm(a, "Save settings");
    await click(a, "Describe request in this tab");
    await input(a, "Describe an API request").fill("get the sample");
    await confirm(a, "Generate");
    await confirm(a, "Regenerate");
    await confirm(a, "Apply to current tab");
    await a.locator("dialog").waitFor({ state: "hidden" });
    assert.equal(
        await input(a, "URL or description").inputValue(),
        origin + "/from-ai",
    );
    await a.waitForFunction(
        () => navigator.serviceWorker?.controller?.state === "activated",
        undefined,
        { timeout: 15000 },
    );
    await a.context().setOffline(true);
    await a.reload();
    await input(a, "URL or description").waitFor();
    assert.equal(
        await input(a, "URL or description").inputValue(),
        origin + "/from-ai",
    );
    assert.deepEqual(errors, []);
    console.log(
        "PASS inline AI, offline restart and local tab recovery",
        engine,
    );
} finally {
    finishLater();
    await browser?.close();
    await Promise.all(profiles.map((context) => context.close()));
    echo.close();
    service?.kill();
    await rm(root, { recursive: true, force: true });
}
