import { test } from "node:test";
import assert from "node:assert/strict";
import { space, field, request, uuid } from "../web/model.js";
import {
    Sync,
    portable,
    envelope,
    RelayError,
    call,
    listSpaces,
} from "../web/sync.js";

const key = "K".repeat(43),
    name = "example",
    tag = '"' + "b".repeat(32) + '"';
function fixture() {
    const local = space("Local");
    const r = {
        ...request(),
        url: "https://example.invalid/items",
        auth: "Basic",
        username: "local-user",
        apiKeyName: "client-info",
        headers: [
            field("Client-Info", "private"),
            field("Authorization", "private"),
            field("Content-Type", "text/plain"),
        ],
        multipartParts: [
            {
                ...field("attachment", "private"),
                kind: "File",
                file: { fileID: uuid() },
                filename: "private",
            },
            { ...field("extra", "private"), isMasked: true, kind: "Text" },
        ],
    };
    local.document.requests.push(r);
    local.document.environments.push(
        {
            id: uuid(),
            name: "local",
            isLocalOnly: true,
            variables: [{ ...field("shared", "private"), isMasked: true }],
        },
        {
            id: uuid(),
            name: "public",
            isLocalOnly: false,
            variables: [field("shared", "private")],
        },
    );
    local.drafts.push({ ...request(), name: "private" });
    const messages = [];
    const client = new Sync(local, key, name, (m) => messages.push(m));
    return { local, client, messages };
}

test("portable selection keeps unfiled structure without local values, file names or drafts", async () => {
    const { local } = fixture();
    const doc = portable(local);
    assert.equal(doc.requests.length, 1);
    assert.equal(doc.requests[0].multipartParts[0].kind, "File");
    assert.equal(doc.requests[0].headers[2].value, "text/plain");
    assert(!JSON.stringify(doc).includes("private"));
    assert.equal(doc.environments.length, 1);
    assert.equal(doc.environments[0].variables[0].isMasked, true);
    const bytes = await (await envelope(key, name, doc, true)).arrayBuffer();
    assert.deepEqual(await envelope(key, name, bytes, false), doc);
    await assert.rejects(envelope(key, "other", bytes, false));
    await assert.rejects(envelope("X".repeat(43), name, bytes, false));
    local.document.requests[0].url = "https://example.invalid/?api_key=private";
    assert.throws(() => portable(local), /credentials/);
});

test("sync detaches omitted private parents and preserves selected public links", async () => {
    const { local } = fixture();
    const [base, child] = local.document.environments;
    base.isDefault = true;
    child.parentID = base.id;
    child.followsWorkspaceDefault = true;
    const isolated = portable(local);
    assert.equal(isolated.environments[0].parentID, undefined);
    assert.equal(isolated.environments[0].followsWorkspaceDefault, false);
    assert.equal(child.parentID, base.id);
    assert.equal(child.followsWorkspaceDefault, true);
    base.isLocalOnly = false;
    for (const follow of [true, false]) {
        child.followsWorkspaceDefault = follow;
        const doc = portable(local);
        const bytes = await (
            await envelope(key, name, doc, true)
        ).arrayBuffer();
        const decoded = await envelope(key, name, bytes, false);
        assert.equal(decoded.environments[1].parentID, base.id);
        assert.equal(decoded.environments[1].followsWorkspaceDefault, follow);
        assert.equal(JSON.stringify(decoded).includes("private"), false);
    }
});

test("conflicting edits pause live transfer until another review", async () => {
    const { local, client, messages } = fixture();
    const doc = portable(local);
    await client.remember(tag, doc);
    local.document.requests[0].name = "newer";
    client.read = async () => ({ tag: "changed", doc });
    client.live = true;
    await client.refresh();
    assert.equal(client.live, false);
    assert.match(messages.at(-1), /Conflict/);
    assert.equal(local.document.requests[0].name, "newer");
    assert.equal(local.sync.tag, tag);
});

test("verifying a cancelled sign-in never replaces a saved link or publishes status", async (t) => {
    const { local, client, messages } = fixture();
    local.sync = { identity: "previous", tag };
    local.live = true;
    const saved = structuredClone(local);
    let release, signal;
    t.mock.method(globalThis, "fetch", (_, options) => {
        signal = options.signal;
        return new Promise((resolve) => (release = resolve));
    });
    const pending = client.connect();
    client.stop();
    assert.equal(signal.aborted, true);
    release(new Response(null, { status: 204 }));
    await assert.rejects(pending, { name: "AbortError" });
    assert.deepEqual(local, saved);
    assert.deepEqual(messages, []);
});

test("link changes require activation after verification", async (t) => {
    const { local, client, messages } = fixture();
    local.sync = { identity: "previous", tag };
    local.live = true;
    t.mock.method(
        globalThis,
        "fetch",
        async () => new Response(null, { status: 204 }),
    );
    await client.connect();
    assert.equal(local.sync.identity, "previous");
    assert.equal(local.live, true);
    assert.deepEqual(messages, []);
    client.activate();
    assert.equal(local.sync, null);
    assert.equal(local.live, undefined);
    assert.equal(messages.length, 1);
});

test("a rejected key pauses reads and event subscriptions without retrying", async (t) => {
    t.mock.method(
        globalThis,
        "fetch",
        async () => new Response("PRIVATE", { status: 401 }),
    );
    for (const events of [false, true]) {
        const { local, client, messages } = fixture();
        const doc = portable(local);
        await client.remember(tag, doc);
        if (events) client.read = async () => ({ tag, doc });
        const schedule = t.mock.method(client, "schedule", () => {});
        local.live = client.live = true;
        await client.refresh();
        await new Promise((resolve) => setImmediate(resolve));
        assert.equal(client.live, false);
        assert.equal(local.live, false);
        assert.equal(schedule.mock.callCount(), 0);
        assert.match(messages.at(-1), /sign in again/);
        assert.doesNotMatch(messages.at(-1), /PRIVATE/);
    }
});

test("temporary service limits back off without disabling sync", async (t) => {
    const { local, client } = fixture();
    await client.remember(tag, portable(local));
    t.mock.method(
        globalThis,
        "fetch",
        async () => new Response(null, { status: 503 }),
    );
    const schedule = t.mock.method(client, "schedule", () => {});
    local.live = client.live = true;
    await client.refresh();
    assert.equal(client.live, true);
    assert.equal(local.live, true);
    assert.equal(schedule.mock.callCount(), 1);
    assert(schedule.mock.calls[0].arguments[0] >= 1000);
});

test("space lists follow valid continuations and support a legacy final page", async (t) => {
    const after = [];
    t.mock.method(globalThis, "fetch", async (url, options) => {
        assert.equal(url, "/v1/spaces");
        after.push(options.headers["X-Rill-After"]);
        if (after.length === 1)
            return new Response("alpha\nbeta", {
                headers: { "X-Rill-Next": "beta" },
            });
        return new Response("gamma");
    });
    const first = await listSpaces(key);
    assert.deepEqual(first, { names: ["alpha", "beta"], next: "beta" });
    assert.deepEqual(await listSpaces(key, first.next), {
        names: ["gamma"],
        next: null,
    });
    assert.deepEqual(after, [undefined, "beta"]);
    await assert.rejects(listSpaces(key, "gamma"), /Invalid space list/);
});

test("sync reads a valid encrypted snapshot in chunks without a length header", async (t) => {
    const { local, client } = fixture();
    const doc = portable(local);
    const bytes = new Uint8Array(
        await (await envelope(key, name, doc, true)).arrayBuffer(),
    );
    t.mock.method(
        globalThis,
        "fetch",
        async () =>
            new Response(
                new ReadableStream({
                    start(controller) {
                        controller.enqueue(bytes.subarray(0, 6));
                        controller.enqueue(bytes.subarray(6, 19));
                        controller.enqueue(bytes.subarray(19));
                        controller.close();
                    },
                }),
                { headers: { ETag: tag } },
            ),
    );
    assert.deepEqual(await client.read(), { tag, doc });
});

test("sync cancels oversized snapshots before consuming the rest of the stream", async (t) => {
    const { local, client } = fixture();
    const original = structuredClone(local);
    const chunk = new Uint8Array(1024 * 1024);
    let headers, cancelled, pulls;
    t.mock.method(
        globalThis,
        "fetch",
        async () =>
            new Response(
                new ReadableStream({
                    pull(controller) {
                        if (++pulls > 34) throw Error("Read beyond the limit");
                        controller.enqueue(chunk);
                    },
                    cancel() {
                        cancelled = true;
                    },
                }),
                { headers },
            ),
    );
    for (const size of [undefined, "32", String(32 * 1024 * 1024 + 34)]) {
        headers = size ? { "Content-Length": size } : {};
        cancelled = false;
        pulls = 0;
        await assert.rejects(client.read(), /Snapshot exceeds limit/);
        assert.equal(cancelled, true);
        assert.deepEqual(local, original);
    }
});

test("reviewed updates drop authorization, keep drafts and preserve a recovery copy", async () => {
    const { local, client } = fixture();
    const doc = portable(local);
    doc.requests[0].url = "https://different.example.invalid";
    await assert.rejects(
        client.receive({ tag, doc }, true),
        /private settings/,
    );
    await client.receive({ tag, doc });
    assert.equal(local.document.requests[0].auth, "None");
    assert.equal(local.document.requests[0].headers[1].enabled, false);
    assert.equal(local.recovery.document.requests[0].auth, "Basic");
    assert.equal(local.document.environments.length, 2);
    assert.equal(local.drafts.length, 1);
});

test("turning off automatic sync cancels an in-flight read before replacement", async () => {
    const { local, client } = fixture();
    const doc = portable(local);
    await client.remember(tag, doc);
    doc.requests[0].name = "newer";
    client.read = async () => {
        client.live = false;
        return { tag: "changed", doc };
    };
    client.live = true;
    await client.refresh();
    assert.notEqual(local.document.requests[0].name, "newer");
    assert.equal(local.sync.tag, tag);
});

test("relay refusals are distinct from the nested target status and never retried", async (t) => {
    const calls = [];
    t.mock.method(globalThis, "fetch", async (url, options) => {
        calls.push([url, options.method, options.redirect]);
        return new Response("PRIVATE", { status: 403 });
    });
    await assert.rejects(call("send", key, "POST"), (error) => {
        assert(error instanceof RelayError);
        assert.equal(error.status, 403);
        assert.doesNotMatch(error.message, /PRIVATE/);
        return true;
    });
    assert.deepEqual(calls, [["/v1/send", "POST", "error"]]);
});
