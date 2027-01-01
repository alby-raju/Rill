export const rillVersion = "1.4.1";
export const rillBuild = "21";

// The browser keeps UI state separate from the Codable workspace shared with macOS.
export const uuid = () => crypto.randomUUID().toUpperCase();
export const field = (name = "", value = "") => ({
    id: uuid(),
    enabled: true,
    name,
    value,
});
export const request = () => ({
    id: uuid(),
    name: "Untitled request",
    url: "",
    method: "GET",
    headers: [],
    parameters: [],
    body: "",
    contentType: "application/json",
    bodyMode: "None",
    auth: "None",
    username: "",
    credential: "",
    timeout: 30,
    expectedStatus: "",
    bodyContains: "",
});
export const workspace = () => ({
    version: 1,
    collections: [],
    requests: [],
    environments: [],
    history: [],
});
export const space = (name) => ({
    id: uuid(),
    name,
    document: workspace(),
    drafts: [],
    tabs: ["space"],
    active: "space",
    closed: [],
    authDefaults: {},
    schemas: {},
    sync: null,
});
export const sensitive = (name) =>
    /authorization|cookie|password|secret|token|apikey|sessionid|credential/i.test(
        name.toLowerCase().replace(/[^a-z]/g, ""),
    );
export const list = (s) => [...s.document.requests, ...s.drafts];
export function check(doc) {
    const ids = new Set();
    if (doc.version !== 1 || !Array.isArray(doc.history))
        throw Error("Unsupported workspace");
    for (const group of [doc.collections, doc.environments, doc.requests]) {
        if (!Array.isArray(group) || group.length > 10000)
            throw Error("Invalid workspace list");
        for (const item of group) {
            if (
                !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(
                    item.id,
                ) ||
                ids.has(item.id) ||
                typeof item.name !== "string"
            )
                throw Error("Invalid or duplicate identity");
            ids.add(item.id);
        }
    }
    for (const r of doc.requests) {
        if (
            typeof r.url !== "string" ||
            typeof r.method !== "string" ||
            typeof r.body !== "string" ||
            !Array.isArray(r.headers) ||
            !Array.isArray(r.parameters) ||
            r.credential ||
            r.preHook ||
            r.postHook ||
            r.binaryFile?.fileID ||
            r.multipartParts?.some((p) => p.file?.fileID)
        )
            throw Error("Unsupported or private request data");
        if (
            r.collectionID &&
            !doc.collections.some((c) => c.id === r.collectionID)
        )
            throw Error("Missing collection");
    }
    checkEnvironmentHierarchy(doc.environments);
    return doc;
}

function checkEnvironmentHierarchy(environments) {
    const roots = environments.filter((e) => e.isDefault);
    if (roots.length > 1 || roots[0]?.parentID)
        throw Error("Invalid workspace default");
    const index = new Map(environments.map((e) => [e.id, e]));
    for (const env of environments) {
        if (
            !Array.isArray(env.variables) ||
            env.variables.some((f) => typeof f?.name !== "string") ||
            (env.followsWorkspaceDefault != null &&
                typeof env.followsWorkspaceDefault !== "boolean") ||
            (env.followsWorkspaceDefault &&
                (!env.parentID || env.parentID !== roots[0]?.id))
        )
            throw Error("Invalid environment settings");
        let item = env;
        for (let depth = 1; item.parentID; depth++) {
            if (depth >= 64)
                throw Error("Environment cycle or excessive depth");
            item = index.get(item.parentID);
            if (!item) throw Error("Invalid environment");
        }
    }
}

export function environmentParent(doc, env) {
    if (!env.parentID) return "";
    // Unmarked links in older documents implicitly followed the default.
    return env.followsWorkspaceDefault !== false &&
        env.parentID === doc.environments.find((e) => e.isDefault)?.id
        ? "default"
        : env.parentID;
}

export function setEnvironmentParent(doc, env, choice) {
    if (!doc.environments.includes(env)) throw Error("Unknown environment");
    const next = { ...env, followsWorkspaceDefault: choice === "default" };
    if (next.followsWorkspaceDefault)
        next.parentID = doc.environments.find((e) => e.isDefault)?.id;
    else if (choice) next.parentID = choice;
    else delete next.parentID;
    checkEnvironmentHierarchy(
        doc.environments.map((e) => (e === env ? next : e)),
    );
    if (next.parentID) env.parentID = next.parentID;
    else delete env.parentID;
    env.followsWorkspaceDefault = next.followsWorkspaceDefault;
}

export function values(doc, id = doc.selectedEnvironmentID) {
    const out = new Map(),
        seen = new Set();
    const masked = new Set(
        doc.environments.flatMap((e) =>
            e.variables.filter((f) => f.isMasked).map((f) => f.name),
        ),
    );
    while (id) {
        if (seen.has(id) || seen.size >= 64)
            throw Error("Environment cycle or excessive depth");
        seen.add(id);
        const env = doc.environments.find((e) => e.id === id);
        if (!env) throw Error("Invalid environment");
        for (let i = env.variables.length - 1; i >= 0; i--) {
            const f = env.variables[i];
            if (f.enabled && f.name && !out.has(f.name))
                out.set(
                    f.name,
                    masked.has(f.name) && !f.isMasked
                        ? { ...f, isMasked: true }
                        : f,
                );
        }
        id = env.parentID;
    }
    return out;
}

export function expand(input, vars, mask = false) {
    let budget = 1048576;
    function apply(text, chain) {
        if (
            typeof text !== "string" ||
            chain.length > 32 ||
            (budget -= text.length) < 0
        )
            throw Error("Variable expansion limit");
        return text.replace(
            /(?<!\\)(\\*)\{\{([^{}]+)\}\}/g,
            (token, slashes, raw) => {
                const key = raw.trim(),
                    prefix = slashes.slice(0, Math.floor(slashes.length / 2));
                if (slashes.length % 2)
                    return prefix + token.slice(slashes.length);
                if (chain.includes(key))
                    throw Error("Circular variable " + key);
                const entry = vars.get(key);
                if (!entry) throw Error("Unresolved variable " + key);
                if (mask && (entry.isMasked || sensitive(entry.name))) {
                    if (mask === "reject")
                        throw Error("Private value in the link base");
                    return prefix + "[masked]";
                }
                return prefix + apply(entry.value, [...chain, key]);
            },
        );
    }
    return apply(input, []);
}

export function variableAt(text, position) {
    for (const match of text.matchAll(/(?<!\\)(\\*)\{\{([^{}]+)\}\}/g)) {
        const start = match.index,
            end = start + match[0].length,
            slashes = match[1];
        if (position >= start && position <= end && slashes.length % 2 === 0) {
            return {
                start,
                end,
                name: match[2].trim(),
                token: match[0],
                slashes,
            };
        }
    }
    return null;
}
export function variableEdit(reference, vars, escape = false) {
    if (escape) return "\\" + reference.token;
    const expanded = expand(reference.token, vars, "reject");
    // Preserve any escaped nested references as literal text after inlining.
    return expanded.replace(
        /(?<!\\)(\\*)\{\{([^{}]+)\}\}/g,
        (_, slashes, key) => slashes.repeat(2) + "\\{{" + key + "}}",
    );
}

export function independentForm(r) {
    const text = (r.multipartParts || []).filter((p) => p.kind !== "File");
    const fields = r.formFields || [];
    if (!fields.length || !text.length) return false;
    return (
        fields.length !== text.length ||
        fields.some((f, i) =>
            ["name", "value", "enabled", "fileTextName"].some(
                (k) => f[k] !== text[i][k],
            ),
        )
    );
}

// Synchronize the common text rows and leave multipart-specific metadata intact.
// Paired fields have stable IDs even when their name repeats.
export function mirrorForm(r, from) {
    const fields = r.formFields || [],
        parts = r.multipartParts || [];
    const text = parts.filter((p) => p.kind !== "File");
    if (from === "Multipart") {
        const masks = new Set(
            fields.filter((f) => f.isMasked).map((f) => f.id),
        );
        r.formFields = text.map(
            ({ id, name, value, enabled, fileTextName, isMasked }) => ({
                id,
                name,
                value,
                enabled,
                ...(fileTextName ? { fileTextName } : {}),
                ...(isMasked || masks.has(id) ? { isMasked: true } : {}),
            }),
        );
    } else if (from === "Form fields") {
        const byID = new Map(text.map((p) => [p.id, p]));
        const fileIDs = new Set(
            parts.filter((p) => p.kind === "File").map((p) => p.id),
        );
        const same = !independentForm(r);
        const rows = fields.map((field, i) => {
            const prev = byID.get(field.id) || (same && text[i]);
            const p = {
                kind: "Text",
                filename: "",
                contentType: "text/plain",
                ...prev,
                ...field,
            };
            if (!field.fileTextName) delete p.fileTextName;
            if (fileIDs.has(p.id)) p.id = uuid();
            return p;
        });
        let i = 0;
        const result = [];
        for (const p of parts) {
            if (p.kind === "File") result.push(p);
            else if (i < rows.length) result.push(rows[i++]);
        }
        r.multipartParts = result.concat(rows.slice(i));
    }
}

export function changeBody(r, mode, replace = false) {
    if (mode === "GraphQL") {
        r.graphql ||= r.inactiveGraphQL || {
            query: "query { __typename }",
            variables: "{}",
            operationName: "",
            introspectOnEndpointChange: false,
        };
        delete r.inactiveGraphQL;
        r.method = "POST";
        return;
    }
    if (r.graphql) {
        r.inactiveGraphQL = r.graphql;
        delete r.graphql;
    }
    if (mode !== r.bodyMode && (replace || !independentForm(r))) {
        if (mode === "Multipart" && (replace || r.formFields?.length))
            mirrorForm(r, "Form fields");
        if (
            mode === "Form fields" &&
            (replace || r.multipartParts?.some((p) => p.kind !== "File"))
        )
            mirrorForm(r, "Multipart");
    }
    if (mode === "Form fields") r.formFields ||= [];
    if (mode === "Multipart") r.multipartParts ||= [];
    r.bodyMode = mode;
}
export function urlParts(r) {
    const names = new Set(
        [...r.url.split(/[?#]/)[0].matchAll(/\/:([\w.-]+)(?=\/|$)/g)].map(
            (m) => m[1],
        ),
    );
    const old = r.pathParameters || [];
    r.pathParameters = [...names].map(
        (name, i) =>
            old.find((f) => f.name === name) ||
            (old.length === names.size && !names.has(old[i].name)
                ? { ...old[i], name }
                : field(name)),
    );
}

export function copiedRequest(r, asDraft, url = null) {
    const draft = { ...structuredClone(r), id: uuid(), name: r.name + " copy" };
    if (url) {
        const next = new URL(url);
        if (!/^https?:$/.test(next.protocol) || next.username || next.password)
            throw Error("Unsafe request link");
        draft.url = next.href;
        delete draft.pathParameters;
        delete draft.apiLink;
    }
    if (asDraft) {
        delete draft.collectionID;
        delete draft.apiLink;
        if (r.collectionID && r.inheritsCollectionAuth !== false) {
            draft.auth = "None";
            draft.username = "";
            draft.credential = "";
            delete draft.authProfileID;
        }
        draft.inheritsCollectionAuth = false;
    }
    // Neither another request nor its duplicated collection may borrow a File
    // already selected in the source tab.
    for (const part of draft.multipartParts || [])
        if (part.kind === "File") {
            part.id = uuid();
            delete part.file;
        }
    return draft;
}

export function addressAction(value) {
    const command = value.trimStart();
    if (/^(?:\/usr\/bin\/)?(?:curl|http|https)\s/.test(command))
        return { command: command.trim() };
    if (value === "?" || value.startsWith("? "))
        return { prompt: value.slice(1).trimStart() };
    return null;
}

// Keep observations separate from the workspace. The relay's own HTTP
// status is never a status returned by the target.
export function transferFinding({
    sender,
    started,
    status,
    relayStatus,
    complete,
}) {
    if (sender !== "browser" && sender !== "relay")
        throw Error("Unknown sender");
    const result = (code, summary, observed = null) =>
        Object.freeze({
            schemaVersion: 1,
            sender,
            status: observed,
            code,
            summary,
        });
    if (!started) return result("notRun", "Stopped before sending.");
    if (sender === "relay" && relayStatus === 403)
        return result(
            "noResponse",
            "The relay declined the request (403). Check the approved origins with the operator. No target response was recorded.",
        );
    if (!Number.isInteger(status) || status < 100 || status > 599)
        return result(
            "outcomeUnknown",
            sender === "relay"
                ? "No target response was recorded. Check the relay and verify the outcome before retrying."
                : "No HTTP response was available to the browser. Check connectivity and browser restrictions. Verify the outcome before retrying.",
        );
    return result(
        "unchecked",
        complete
            ? "No checks ran."
            : "HTTP " +
                  status +
                  " observed. The body is unavailable. No checks ran.",
        status,
    );
}

export class SessionCredentials extends Map {
    #versions = new Map();
    set(id, value) {
        this.#versions.set(id, uuid());
        return super.set(id, value);
    }
    delete(id) {
        this.#versions.delete(id);
        return super.delete(id);
    }
    clear() {
        this.#versions.clear();
        super.clear();
    }
    version(id) {
        return this.#versions.get(id);
    }
}

// Only keep this identity in memory. A schema saved in browser storage must be
// explicitly rebound after reloading the app or changing connection settings.
export function schemaIdentity(s, r, secrets) {
    const parent = s.authDefaults[r.collectionID];
    const source = parent && r.inheritsCollectionAuth !== false ? parent : r;
    const { id, auth, username, apiKeyName, apiKeyLocation } = source;
    return JSON.stringify([
        r.url,
        r.headers,
        r.pathParameters,
        r.parameters,
        r.collectionID,
        r.inheritsCollectionAuth,
        s.document.selectedEnvironmentID,
        [...values(s.document)],
        id,
        auth,
        username,
        apiKeyName,
        apiKeyLocation,
        secrets.version(id),
    ]);
}

export function freshPage(address, includeQuery = false) {
    const url = new URL(address);
    if (
        url.username ||
        url.password ||
        !(
            url.protocol === "https:" ||
            (url.protocol === "http:" &&
                ["127.0.0.1", "[::1]"].includes(url.hostname))
        )
    )
        throw Error("Use HTTPS or numeric loopback to open a live page");
    url.hash = "";
    if (!includeQuery) url.search = "";
    return url.href;
}

export function editorBase(s, r) {
    try {
        const vars = values(s.document);
        const expandBase = (v) => expand(v, vars, "reject");
        let address = expandBase(r.url.trim().split(/[?#]/)[0]);
        if (!address || address.includes("\\") || address.includes("{{"))
            return null;
        if (!address.includes("://")) address = "https://" + address;
        const url = new URL(address);
        if (!/^https?:$/.test(url.protocol) || url.username || url.password)
            return null;
        url.search = "";
        url.hash = "";
        url.pathname = url.pathname.replace(/\/:([\w.-]+)(?=\/|$)/g, (_, k) => {
            const f = r.pathParameters?.find(
                (row) => row.enabled && row.name === k,
            );
            if (!f || f.isMasked || sensitive(k))
                throw Error("Unavailable parameter");
            const value = expandBase(f.value);
            if (!value || value === "." || value === "..")
                throw Error("Invalid parameter");
            return "/" + encodeURIComponent(value);
        });
        return url.href;
    } catch {
        return null;
    }
}

const quote = (value) => "'" + value.replaceAll("'", "'\\''") + "'";
export function prepare(s, r, privateFields, files, preview = false) {
    const variables = values(s.document);
    const resolve = (t) => expand(t, variables, preview);
    const parent = s.authDefaults[r.collectionID];
    const source = parent && r.inheritsCollectionAuth !== false ? parent : r;
    const privateName = (name) =>
        sensitive(name) ||
        name.toLowerCase() === source.apiKeyName?.toLowerCase();
    const resolveField = (f) =>
        preview && (privateName(resolve(f.name)) || f.isMasked)
            ? "[masked]"
            : resolve(f.value);
    let address = resolve(r.url.trim());
    if (!address) throw Error("Enter an HTTP or HTTPS URL");
    if (!address.includes("://")) address = "https://" + address;
    const url = new URL(address);
    if (
        !["https:", "http:"].includes(url.protocol) ||
        url.username ||
        url.password
    )
        throw Error("Use HTTP(S) without embedded credentials");
    url.hash = "";
    url.pathname = url.pathname.replace(/\/:([\w.-]+)(?=\/|$)/g, (_, k) => {
        const f = r.pathParameters?.find(
            (row) => row.enabled && row.name === k,
        );
        if (!f) throw Error("Set a value for " + k);
        const v = resolveField(f);
        if (!v || v === "." || v === "..") throw Error("Invalid path segment");
        return "/" + encodeURIComponent(v);
    });
    for (const f of r.parameters)
        if (f.enabled && f.name)
            url.searchParams.append(resolve(f.name), resolveField(f));
    if (preview)
        for (const k of [...url.searchParams.keys()])
            if (privateName(k)) url.searchParams.set(k, "[masked]");
    const headers = new Headers();
    for (const f of r.headers)
        if (f.enabled && f.name) {
            const name = resolve(f.name);
            if (
                /^(host|cookie|content-length|transfer-encoding|connection|origin|referer|sec-.*|proxy-.*)$/i.test(
                    name,
                )
            )
                throw Error("Browser controls header " + name);
            headers.append(name, resolveField(f));
        }
    const token = privateFields.get(source.id);
    const auth = source.auth;
    if (auth && auth !== "None") {
        if (!preview && !token)
            throw Error("Enter credentials in Auth before sending");
        if (headers.has("authorization"))
            throw Error("Use a single authorization source");
        const credential = preview ? "[masked]" : token;
        if (auth === "Basic") {
            const bytes = new TextEncoder().encode(
                resolve(source.username) + ":" + credential,
            );
            if (bytes.length > 8192) throw Error("Credentials too long");
            headers.set(
                "Authorization",
                preview
                    ? "[masked]"
                    : "Basic " + btoa(String.fromCharCode(...bytes)),
            );
        } else if (auth === "Bearer token")
            headers.set("Authorization", "Bearer " + credential);
        else if (auth === "API key") {
            if (!source.apiKeyName) throw Error("Enter a key name");
            if (source.apiKeyLocation === "Query")
                url.searchParams.set(source.apiKeyName, credential);
            else headers.set(source.apiKeyName, credential);
        } else throw Error("Unsupported authentication");
    }
    const method = r.method.trim().toUpperCase();
    if (!/^[!#$%&'*+.^_|~0-9A-Z-]{1,64}$/.test(method))
        throw Error("Invalid HTTP method");
    let body,
        description = "",
        type = "";
    if (r.graphql) {
        const gql = r.graphql,
            variables = JSON.parse(resolve(gql.variables || "{}"));
        if (
            !variables ||
            Array.isArray(variables) ||
            typeof variables !== "object"
        )
            throw Error("GraphQL variables must be an object");
        body = JSON.stringify({
            query: resolve(gql.query),
            variables,
            operationName: gql.operationName || undefined,
        });
        type = "application/json";
    } else if (r.bodyMode === "Raw text" || (!r.bodyMode && r.body)) {
        body = resolve(r.body);
        type = r.contentType;
    } else if (r.bodyMode === "Form fields") {
        const form = new URLSearchParams();
        for (const f of r.formFields || [])
            if (f.enabled && f.name) {
                if (f.fileTextName) throw Error("Reselect text file");
                form.append(resolve(f.name), resolveField(f));
            }
        body = form.toString();
        type = "application/x-www-form-urlencoded";
    } else if (r.bodyMode === "Multipart") {
        body = new FormData();
        if (headers.has("content-type"))
            throw Error("Let the browser set the multipart boundary");
        for (const p of r.multipartParts || [])
            if (p.enabled && p.name) {
                const name = resolve(p.name);
                if (p.fileTextName) throw Error("Reselect text file");
                if (p.kind === "File") {
                    const file = files.get(p.id);
                    if (!preview && !file)
                        throw Error("Choose a file for " + name);
                    if (file && !preview)
                        body.append(
                            name,
                            p.contentType && p.contentType !== file.type
                                ? file.slice(0, file.size, p.contentType)
                                : file,
                            p.filename || file.name,
                        );
                    description += name + " = [file]\n";
                } else {
                    const value = resolveField(p);
                    body.append(
                        name,
                        p.kind === "JSON"
                            ? new Blob([value], { type: "application/json" })
                            : value,
                    );
                    description += name + " = " + value + "\n";
                }
            }
    } else if (r.bodyMode === "Binary file") {
        body = preview ? undefined : files.get(r.id);
        if (!preview && !body) throw Error("Choose a file");
        type = r.binaryContentType || body?.type || "application/octet-stream";
        description = "[file]";
    }
    if (type && !headers.has("content-type")) headers.set("content-type", type);
    if (typeof body === "string") description = body;
    const lines = [...headers].map(([k, v]) => k + ": " + v);
    const raw = [
        method + " " + url.pathname + url.search + " HTTP/1.1",
        "Host: " + url.host,
        ...lines,
        "",
        description,
    ].join("\n");
    const curl = [
        "curl",
        "-X",
        quote(method),
        quote(url.href),
        ...lines.flatMap((l) => ["-H", quote(l)]),
    ];
    const http = [
        "http",
        method,
        quote(url.href),
        ...lines.map((l) => quote(l.replace(": ", ":"))),
    ];
    if (typeof body === "string") {
        curl.push("--data-binary", quote(body));
        http.push("--raw", quote(body));
    }
    const upload =
        !r.graphql &&
        (r.bodyMode === "Binary file" || r.bodyMode === "Multipart");
    const fileHint =
        "Use the request editor to attach files. Copying this command would omit multipart or binary data.";
    return {
        url: url.href,
        method,
        headers,
        body,
        raw,
        curl: upload ? fileHint : curl.join(" "),
        http: upload ? fileHint : http.join(" "),
    };
}

// Prepare once so the request line, boundary, copies and binary exports all
// describe the same snapshot. Never send these bytes to a conversion service.
export async function localSnapshot(s, r, secrets, files) {
    const prepared = prepare(s, r, secrets, files);
    const { url, method, body } = prepared;
    const address = new URL(url),
        headers = new Headers(prepared.headers);
    const line = method + " " + address.pathname + address.search + " HTTP/1.1";
    let payload = new Blob();
    if (body !== undefined) {
        const encoded = new Response(body, { headers });
        if (encoded.headers.has("content-type"))
            headers.set("content-type", encoded.headers.get("content-type"));
        payload = await encoded.blob();
    }
    const lines = [...headers].map(([name, value]) => name + ": " + value);
    const head = ["Host: " + address.host, ...lines].join("\r\n");
    const prefix = line + "\r\n" + head + "\r\n\r\n";
    const message = new Blob([prefix, payload]);
    if (message.size > 16 * 1024 * 1024)
        throw Error("Complete preview exceeds 16 MiB");
    const bytes = new Uint8Array(await payload.arrayBuffer());
    let text,
        isBinary = false;
    try {
        text = new TextDecoder("utf-8", {
            fatal: true,
            ignoreBOM: true,
        }).decode(bytes);
        if (text.includes("\0")) throw Error();
    } catch {
        isBinary = true;
    }
    const encode = () => {
        if (bytes.toBase64) return bytes.toBase64();
        let raw = "";
        for (let offset = 0; offset < bytes.length; offset += 8192)
            raw += String.fromCharCode(
                ...bytes.subarray(offset, offset + 8192),
            );
        return btoa(raw);
    };
    if (isBinary) text = encode();
    const bodyText = isBinary ? "[base64]\n" + text : text;
    const views = {
        HTTP: prefix + bodyText,
        URL: url,
        "Request line": line,
        Headers: head,
        Body: bodyText,
    };
    if (message.size <= 1048576) {
        const stdin =
            body === undefined
                ? ""
                : "printf %s " +
                  quote(isBinary ? text : encode()) +
                  " | openssl base64 -d -A | ";
        views.cURL =
            stdin +
            [
                "curl",
                "-X",
                quote(method),
                quote(url),
                ...lines.flatMap((l) => ["-H", quote(l)]),
                ...(body === undefined ? [] : ["--data-binary", "@-"]),
            ].join(" ");
        views.HTTPie =
            stdin +
            [
                "http",
                ...(body === undefined ? ["--ignore-stdin"] : []),
                quote(method),
                quote(url),
                ...lines.map((l) => quote(l.replace(": ", ":"))),
            ].join(" ");
    }
    return { views, message, payload, isBinary };
}

// Use IndexedDB's serializable read/write transactions to reject stale tabs.
export async function openLibrary() {
    const db = await new Promise((ok, fail) => {
        const q = indexedDB.open("rill.browser", 1);
        q.onupgradeneeded = () => q.result.createObjectStore("state");
        q.onsuccess = () => ok(q.result);
        q.onerror = () => fail(q.error);
    });
    const load = () =>
        new Promise((ok, fail) => {
            const q = db
                .transaction("state")
                .objectStore("state")
                .get("library");
            q.onsuccess = () => ok(q.result);
            q.onerror = () => fail(q.error);
        });
    const data = (await load()) || {
        revision: 0,
        spaces: [space("My workspace")],
        active: 0,
    };
    let revision = data.revision;
    let queue = Promise.resolve();
    function save() {
        queue = queue.then(
            () =>
                new Promise((ok, fail) => {
                    const tx = db.transaction("state", "readwrite"),
                        store = tx.objectStore("state");
                    const read = store.get("library");
                    read.onsuccess = () => {
                        if ((read.result?.revision || 0) !== revision) {
                            tx.abort();
                            return;
                        }
                        store.put(
                            { ...data, revision: revision + 1 },
                            "library",
                        );
                    };
                    tx.oncomplete = () => {
                        revision++;
                        ok();
                    };
                    tx.onabort = () =>
                        fail(
                            Error(
                                "Save stopped. A different tab has newer edits or storage is full. Export your work before reloading.",
                            ),
                        );
                }),
        );
        return queue;
    }
    return { data, save };
}
