// Round-trip a synthetic account between Web Crypto and the native client.
import { Sync, portable } from "../web/sync.js";
import {
    space,
    request,
    field,
    changeBody,
    uuid,
    prepare,
} from "../web/model.js";
import assert from "node:assert/strict";

const endpoint = new URL(process.argv[2]);
assert.equal(endpoint.hostname, "127.0.0.1");
const send = globalThis.fetch;
globalThis.fetch = (path, args) => send(new URL(path, endpoint), args);
const local = space("fixture");
const client = new Sync(
    local,
    process.env.RILL_FIXTURE_KEY,
    "browser",
    () => {},
);
await client.connect();
const remote = await client.read();
assert(!JSON.stringify(remote.doc).includes("private-value"));
await client.receive(remote);
const doc = local.document;
const edited = doc.requests[0];
const collection = doc.collections[0];
assert.deepEqual(collection.icon, { name: "rocket", color: "green" });

function add(name, mode, unfiled = false) {
    const item = {
        ...request(),
        name,
        url: "https://example.invalid/photo",
        method: "POST",
    };
    if (!unfiled) item.collectionID = collection.id;
    changeBody(item, mode);
    doc.requests.push(item);
    return item;
}
if (process.argv[3] === "verify") {
    assert.equal(edited.name, "Updated on Mac");
    assert.equal(doc.environments.length, 2);
    const [base, child] = doc.environments;
    assert.equal(child.parentID, base.id);
    doc.selectedEnvironmentID = child.id;
    assert.equal(child.variables[1].value, "");
    assert.equal(child.variables[1].enabled, false);
    const [empty, upload, text, form, binary, graph] = doc.requests;
    assert(
        [empty, text, form, binary, graph].every(
            (item) => item.collectionID === collection.id,
        ),
    );
    assert.equal(upload.collectionID, undefined);
    const encode = (item) => prepare(local, item, new Map(), new Map());
    assert.equal(encode(text).url, "https://example.invalid/items/a%2Fb");
    assert.equal(encode(text).body, "Hi, Lima");
    assert.equal(encode(form).body, "tag=one&tag=two+words");
    assert.equal(upload.multipartParts[1].value, "");
    assert.equal(upload.multipartParts[1].enabled, false);
    assert.equal(upload.multipartParts[2].file, undefined);
    assert.equal(binary.binaryFile, undefined);
    assert.throws(() => encode(upload), /Choose a file/);
    assert.throws(() => encode(binary), /Choose a file/);
    assert.equal(graph.graphql.schemaSnapshot, undefined);
    assert.deepEqual(JSON.parse(encode(graph).body).variables, {
        place: "Lima",
    });
    assert.equal(graph.body, "Inactive original");
    assert.equal(text.inactiveGraphQL.operationName, "Hidden");
    assert.deepEqual(portable(local), remote.doc);
    console.log(
        "PASS browser and Mac sync with all body modes, linked environments, redaction and upload reselection",
    );
} else {
    assert.equal(edited.name, "Mac to browser");
    edited.name = "Edited in browser";
    edited.parameters.push(field("q", "snow ☃"));
    const base = {
        id: uuid(),
        name: "Defaults",
        isLocalOnly: false,
        isDefault: true,
        color: "orange",
        variables: [
            field("host", "https://example.invalid"),
            field("city", "London"),
        ],
    };
    const child = {
        id: uuid(),
        name: "Staging",
        parentID: base.id,
        isLocalOnly: false,
        variables: [field("city", "Lima"), field("shared", "private-value")],
    };
    const hidden = {
        id: uuid(),
        name: "Local browser",
        isLocalOnly: true,
        variables: [{ ...field("shared", "private-value"), isMasked: true }],
    };
    doc.environments.push(base, child, hidden);
    doc.selectedEnvironmentID = child.id;
    const upload = add("Browser unfiled", "Form fields", true);
    upload.formFields.push(field("caption", "hello"), {
        ...field("marked", "private-value"),
        isMasked: true,
    });
    changeBody(upload, "Multipart");
    upload.multipartParts.push({
        ...field("picture"),
        kind: "File",
        filename: "private-value.jpg",
        contentType: "image/jpeg",
    });
    const text = add("Raw", "GraphQL");
    text.graphql.operationName = "Hidden";
    text.graphql.query = "query Hidden { __typename }";
    text.graphql.schemaEndpoint = "private-value";
    changeBody(text, "Raw text");
    text.contentType = "text/plain";
    text.body = "Hi, {{city}}";
    text.url = "{{host}}/items/:item";
    text.pathParameters = [field("item", "a/b")];
    const form = add("Pairs", "Form fields");
    form.formFields.push(field("tag", "one"), field("tag", "two words"), {
        ...field("file", "private-value"),
        fileTextName: "private-value.txt",
        enabled: false,
    });
    const binary = add("Binary", "Binary file");
    binary.binaryContentType = "application/pdf";
    const graph = add("Query", "Raw text");
    graph.body = "Inactive original";
    changeBody(graph, "GraphQL");
    Object.assign(graph.graphql, {
        query: "query Search($place: String!) { find(place: $place) }",
        variables: '{"place":"{{city}}"}',
        operationName: "Search",
        schemaSnapshot: "private-value",
        introspectOnEndpointChange: true,
    });
    local.authDefaults[collection.id] = {
        auth: "API key",
        apiKeyName: "X-Access",
    };
    graph.headers.push(field("X-Access", "private-value"));
    local.drafts.push({ ...request(), name: "private-value draft" });
    const outgoing = portable(local);
    assert(!JSON.stringify(outgoing).includes("private-value"));
    assert.equal(outgoing.requests[1].multipartParts[1].enabled, false);
    await client.send(outgoing, remote.tag);
}
client.stop();
