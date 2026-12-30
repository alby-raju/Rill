import test from "node:test";
import assert from "node:assert/strict";
import {
    localSnapshot,
    SessionCredentials,
    variableAt,
    variableEdit,
    addressAction,
    transferFinding,
    changeBody,
    copiedRequest,
    editorBase,
    expand,
    check,
    environmentParent,
    setEnvironmentParent,
    field,
    freshPage,
    independentForm,
    mirrorForm,
    prepare,
    request,
    schemaIdentity,
    space,
    urlParts,
    uuid,
    values,
} from "../web/model.js";
import { portable } from "../web/sync.js";

const example = () => ({ ...request(), url: "https://example.invalid/api" });
const part = (kind, value) => ({
    ...field("repeat", value),
    kind,
    filename: "",
    contentType: "text/plain",
});

test("environment choices distinguish default, pin and standalone across backups", () => {
    const d = space("Local").document;
    const base = {
        id: uuid(),
        name: "Base",
        isDefault: true,
        variables: [field("region", "west")],
    };
    const env = {
        id: uuid(),
        name: "Dev",
        parentID: base.id,
        variables: [field("host", "local")],
    };
    const child = {
        id: uuid(),
        name: "Nested",
        parentID: env.id,
        variables: [],
    };
    d.environments.push(base, env, child);
    assert.equal(environmentParent(d, env), "default");
    setEnvironmentParent(d, env, base.id);
    const restored = check(JSON.parse(JSON.stringify(d)));
    assert.equal(
        environmentParent(restored, restored.environments[1]),
        base.id,
    );
    assert.equal(values(d, child.id).get("region").value, "west");
    setEnvironmentParent(d, env, "");
    assert.equal(environmentParent(d, env), "");
    assert.equal(values(d, child.id).has("region"), false);
    assert.equal(values(d, child.id).get("host").value, "local");
    setEnvironmentParent(d, env, "default");
    const before = structuredClone(d);
    for (const invalid of [child.id, env.id, uuid()])
        assert.throws(() => setEnvironmentParent(d, env, invalid));
    assert.throws(() => setEnvironmentParent(d, base, env.id));
    assert.deepEqual(d, before);
    env.parentID = child.id;
    assert.throws(() => check(d), /Invalid environment/);
});

test("masked overrides stay masked in nested expansions, preview, links and sync", () => {
    const s = space("Local"),
        parent = uuid(),
        child = uuid();
    const secret = "PRIVATE_TEST_VALUE";
    const root = {
        id: parent,
        name: "Defaults",
        isDefault: true,
        isLocalOnly: true,
        variables: [{ ...field("shared", "default"), isMasked: true }],
    };
    const env = {
        id: child,
        name: "Child",
        parentID: parent,
        isLocalOnly: false,
        variables: [field("shared", secret), field("indirect", "{{shared}}")],
    };
    s.document.environments = [root, env];
    s.document.selectedEnvironmentID = child;
    const vars = values(s.document);
    assert.equal(expand("{{indirect}}", vars), secret);
    assert.equal(expand("{{indirect}}", vars, true), "[masked]");
    assert.equal(expand("\\{{indirect}}", vars, true), "{{indirect}}");
    assert.equal(expand("\\\\{{indirect}}", vars, true), "\\[masked]");
    assert.equal(expand("\\\\\\{{indirect}}", vars, true), "\\{{indirect}}");
    const r = {
        ...example(),
        url: "https://example.invalid/{{indirect}}",
        headers: [field("X-Region", "{{indirect}}")],
    };
    const preview = prepare(s, r, new Map(), new Map(), true);
    assert(!preview.raw.includes(secret));
    assert(!preview.curl.includes(secret));
    assert.equal(editorBase(s, r), null);
    assert(!JSON.stringify(portable(s)).includes(secret));
    delete env.parentID;
    assert.equal(values(s.document).get("shared").isMasked, true);
    assert.equal(env.variables[0].isMasked, undefined);
});

test("inline value and escape operate only on a selected live reference", () => {
    const vars = new Map([
        ["base", field("base", "https://example.invalid")],
        ["key", { ...field("key", "private"), isMasked: true }],
    ]);
    const text = "{{base}}/{{key}}";
    const base = variableAt(text, 3);
    assert.equal(variableEdit(base, vars), "https://example.invalid");
    assert.equal(variableEdit(base, vars, true), "\\{{base}}");
    assert.equal(variableAt("\\{{base}}", 3), null);
    assert.throws(() => variableEdit(variableAt(text, 12), vars), /Private/);
    const nested = field("nested", "\\{{key}}");
    vars.set("nested", nested);
    assert.equal(variableEdit(variableAt("{{nested}}", 3), vars), "\\{{key}}");
});

test("preview masks sensitive names even when the header name is a variable", () => {
    const s = space("Preview"),
        id = uuid();
    s.document.selectedEnvironmentID = id;
    s.document.environments = [
        { id, name: "Env", variables: [field("name", "Authorization")] },
    ];
    const r = { ...example(), headers: [field("{{name}}", "Bearer PRIVATE")] };
    const result = prepare(s, r, new Map(), new Map(), true);
    for (const text of [result.raw, result.curl, result.http])
        assert(!text.includes("PRIVATE"));
});

test("editor links expand nested bases and paths without query or body data", () => {
    const s = space("Links"),
        id = uuid();
    s.document.selectedEnvironmentID = id;
    s.document.environments = [
        {
            id,
            name: "Dev",
            variables: [
                field("base", "https://{{host}}"),
                field("host", "example.invalid"),
            ],
        },
    ];
    const r = {
        ...request(),
        url: "{{base}}/items/:id/details?token={{secret:private}}#hash",
        bodyMode: "Raw text",
        body: "{{unknown}}",
    };
    urlParts(r);
    r.pathParameters[0].value = "one/two";
    assert.equal(
        editorBase(s, r),
        "https://example.invalid/items/one%2Ftwo/details",
    );
    r.pathParameters[0].isMasked = true;
    assert.equal(editorBase(s, r), null);
    r.url = "https://a:b@example.invalid";
    assert.equal(editorBase(s, r), null);
});

test("form switching preserves duplicate text, JSON, file positions and references", () => {
    const r = { ...example(), method: "POST", bodyMode: "Multipart" };
    const file = { ...part("File", ""), enabled: false };
    const json = { ...part("JSON", "{}"), contentType: "application/json" };
    r.multipartParts = [
        part("Text", "one"),
        file,
        json,
        {
            ...part("Text", "unselected"),
            enabled: false,
            fileTextName: "local.txt",
        },
    ];
    changeBody(r, "Form fields");
    assert.deepEqual(
        r.formFields.map((f) => f.value),
        ["one", "{}", "unselected"],
    );
    assert.equal(r.formFields[2].fileTextName, "local.txt");
    r.formFields[0].value = "two";
    mirrorForm(r, "Form fields");
    changeBody(r, "Raw text");
    changeBody(r, "GraphQL");
    changeBody(r, "Multipart");
    assert.deepEqual(r.multipartParts[1], file);
    assert.deepEqual(r.multipartParts[2], json);
    assert.equal(r.multipartParts[0].value, "two");
    changeBody(r, "Form fields");
    assert.equal(
        prepare(space("Forms"), r, new Map(), new Map()).body,
        "repeat=two&repeat=%7B%7D",
    );
    r.formFields[2].enabled = true;
    assert.throws(
        () => prepare(space("Forms"), r, new Map(), new Map()),
        /Reselect/,
    );
    r.formFields = [];
    mirrorForm(r, "Form fields");
    changeBody(r, "Multipart");
    assert.deepEqual(r.multipartParts, [file]);
});

test("independent alternatives are retained until replacement is approved", () => {
    const r = {
        ...request(),
        bodyMode: "Form fields",
        formFields: [field("q", "form")],
        multipartParts: [part("Text", "multipart")],
    };
    assert(independentForm(r));
    changeBody(r, "Multipart");
    assert.equal(r.multipartParts[0].value, "multipart");
    changeBody(r, "Form fields", true);
    assert.equal(r.formFields[0].value, "multipart");
    assert(!independentForm(r));
});

test("copies have independent upload slots and a draft cannot revive dormant auth", () => {
    const r = {
        ...example(),
        collectionID: uuid(),
        auth: "Basic",
        username: "test",
        inheritsCollectionAuth: true,
        multipartParts: [part("File", "")],
    };
    const draft = copiedRequest(r, true, "https://other.invalid");
    assert.notEqual(draft.multipartParts[0].id, r.multipartParts[0].id);
    assert.equal(draft.auth, "None");
    assert.equal(draft.inheritsCollectionAuth, false);
    assert.equal(draft.collectionID, undefined);
    const saved = copiedRequest(r, false);
    assert.equal(saved.collectionID, r.collectionID);
    assert.notEqual(saved.multipartParts[0].id, r.multipartParts[0].id);
    assert.throws(() => copiedRequest(r, true, "file:///bad"));
});

test("schema eligibility follows variables, headers, inherited auth and private rotation", () => {
    const s = space("GraphQL"),
        collectionID = uuid(),
        env = uuid(),
        secrets = new SessionCredentials();
    const base = { ...field("base", "https://one.invalid"), isMasked: true };
    const header = field("region", "west");
    s.document.environments = [{ id: env, variables: [base, header] }];
    s.document.selectedEnvironmentID = env;
    const r = {
        ...request(),
        url: "{{base}}/graphql",
        collectionID,
        headers: [field("X-Region", "{{region}}")],
    };
    changeBody(r, "GraphQL");
    const identity = () => schemaIdentity(s, r, secrets);
    let key = identity();
    r.graphql.query = "{ other }";
    assert.equal(identity(), key);
    for (const change of [
        () => (base.value = "https://two.invalid"),
        () => (header.value = "east"),
        () =>
            (s.authDefaults[collectionID] = {
                id: collectionID,
                auth: "Bearer token",
            }),
        () => secrets.set(collectionID, "TRANSIENT_SECRET"),
        () => (r.inheritsCollectionAuth = false),
    ]) {
        change();
        assert.notEqual(identity(), key);
        key = identity();
        assert(!key.includes("TRANSIENT_SECRET"));
    }
    assert(!JSON.stringify(s).includes("TRANSIENT_SECRET"));
});

test("address review routes commands before prompts and ordinary URLs stay editable", () => {
    assert.deepEqual(addressAction("curl https://example.invalid"), {
        command: "curl https://example.invalid",
    });
    assert.deepEqual(addressAction("http GET url"), {
        command: "http GET url",
    });
    assert.equal(addressAction("Show recent issues"), null);
    assert.deepEqual(addressAction("? Find a user"), { prompt: "Find a user" });
    for (const input of [
        "https://example.invalid/path with spaces",
        "example.invalid",
        "{{base}}/a b",
        ":8080/items",
    ])
        assert.equal(addressAction(input), null);
});

test("complete preview uses one multipart boundary and preserves exported bytes", async () => {
    const s = space("Preview"),
        file = part("File", ""),
        token = "PRIVATE";
    const r = {
        ...example(),
        auth: "Bearer token",
        method: "POST",
        bodyMode: "Multipart",
        multipartParts: [part("Text", "test"), file],
    };
    const files = new Map([
        [file.id, new File([new Uint8Array([0, 255, 129])], "local.bin")],
    ]);
    const secrets = new SessionCredentials();
    secrets.set(r.id, token);
    const safe = prepare(s, r, secrets, files, true);
    assert(!safe.raw.includes(token));
    assert(!safe.raw.includes("local.bin"));
    const { views, isBinary, message, payload } = await localSnapshot(
        s,
        r,
        secrets,
        files,
    );
    assert(isBinary);
    const boundary = views.Headers.match(/boundary=([^\r\n]+)/)[1];
    assert((await payload.text()).includes("--" + boundary));
    assert(views.HTTP.includes(token));
    assert(views.cURL.includes(boundary));
    assert(views.HTTPie.includes(boundary));
    const bytes = new Uint8Array(await message.arrayBuffer());
    assert.deepEqual(
        bytes.slice(-payload.size),
        new Uint8Array(await payload.arrayBuffer()),
    );
});

test("live page review drops query by default and never sends a fragment", () => {
    const input = "https://example.invalid/verify?t=test#fragment";
    assert.equal(freshPage(input), "https://example.invalid/verify");
    assert.equal(
        freshPage(input, true),
        "https://example.invalid/verify?t=test",
    );
    for (const address of [
        "http://example.invalid",
        "https://a:b@example.invalid",
        "file:///bad",
        "javascript:bad",
    ])
        assert.throws(() => freshPage(address));
    assert.equal(freshPage("http://127.0.0.1:8080"), "http://127.0.0.1:8080/");
});

test("X09 distinguishes missing browser evidence, a relay refusal and a target error", () => {
    const direct = { sender: "browser", started: true };
    const offline = transferFinding({
        ...direct,
        body: "PRIVATE",
        url: "https://private.invalid",
        message: "CORS",
    });
    assert.equal(offline.code, "outcomeUnknown");
    assert.equal(offline.status, null);
    assert.doesNotMatch(
        JSON.stringify(offline),
        /CORS|PRIVATE|private.invalid/,
    );
    assert.equal(transferFinding({ ...direct, started: false }).code, "notRun");
    assert.equal(transferFinding({ ...direct, status: 0 }).status, null);
    const relay = { sender: "relay", started: true };
    const denied = transferFinding({ ...relay, relayStatus: 403 });
    assert.equal(denied.code, "noResponse");
    assert.equal(denied.status, null);
    assert.match(denied.summary, /relay declined/i);
    for (const sender of [direct, relay]) {
        const refused = transferFinding({
            ...sender,
            status: 403,
            complete: true,
        });
        assert.equal(refused.code, "unchecked");
        assert.equal(refused.status, 403);
        assert.equal(refused.sender, sender.sender);
        assert.match(refused.summary, /No checks/);
        assert.match(
            transferFinding({ ...sender, status: 200 }).summary,
            /body is unavailable/,
        );
    }
});
