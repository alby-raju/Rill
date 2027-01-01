import { workspace, check, sensitive, rillBuild } from "./model.js";
const encoder = new TextEncoder(),
    decoder = new TextDecoder("utf-8", { fatal: true });
const prefix = encoder.encode("RILL2");
const limit = 32 * 1024 * 1024;
// CryptoKit AES.GCM combined representation: prefix, 96-bit IV, ciphertext, tag.
export async function envelope(key, space, input, encrypt) {
    const info = encoder.encode("app.rill.sync.v2/" + space);
    const material = await crypto.subtle.importKey(
        "raw",
        encoder.encode(key),
        "HKDF",
        false,
        ["deriveKey"],
    );
    const storage = await crypto.subtle.deriveKey(
        { name: "HKDF", salt: prefix, info, hash: "SHA-256" },
        material,
        { name: "AES-GCM", length: 256 },
        false,
        ["encrypt", "decrypt"],
    );
    if (encrypt) {
        const bytes = encoder.encode(JSON.stringify(input));
        if (bytes.length > limit) throw Error("Selection exceeds 32 MiB");
        const iv = crypto.getRandomValues(new Uint8Array(12));
        const sealed = await crypto.subtle.encrypt(
            { name: "AES-GCM", iv, additionalData: info },
            storage,
            bytes,
        );
        return new Blob([prefix, iv, sealed], {
            type: "application/octet-stream",
        });
    }
    if (
        input.byteLength > limit + 33 ||
        input.byteLength <= 33 ||
        decoder.decode(input.slice(0, 5)) !== "RILL2"
    )
        throw Error("Upgrade the remote snapshot in Rill for Mac first");
    const bytes = await crypto.subtle.decrypt(
        { name: "AES-GCM", iv: input.slice(5, 17), additionalData: info },
        storage,
        input.slice(17),
    );
    const doc = check(JSON.parse(decoder.decode(bytes)));
    const allowed = (obj, keys) =>
        Object.keys(obj).every((k) => keys.split(" ").includes(k));
    if (
        !allowed(doc, "version requests collections environments history") ||
        doc.history.length ||
        doc.environments.some((e) => e.isLocalOnly !== false) ||
        doc.collections.some((c) => c.authProfileID) ||
        doc.requests.some(
            (r) =>
                !allowed(
                    r,
                    "id collectionID name method url headers parameters pathParameters body hasTextAlternative contentType bodyMode formFields multipartParts binaryContentType auth username credential timeout assertions extractions graphql inactiveGraphQL expectedStatus bodyContains",
                ),
        )
    )
        throw Error("Private or unknown sync data");
    const safe = portable({ document: doc, authDefaults: {} });
    const canonical = (object) =>
        JSON.stringify(object, (_, v) =>
            v && typeof v === "object" && !Array.isArray(v)
                ? Object.fromEntries(
                      Object.keys(v)
                          .sort()
                          .map((k) => [k, v[k]]),
                  )
                : v,
        );
    if (canonical(safe) !== canonical(doc))
        throw Error("Private fields in server snapshot");
    return doc;
}
export function portable(s) {
    const source = s.document;
    const doc = workspace();
    const names = new Set(
        [...Object.values(s.authDefaults || {}), ...source.requests]
            .map((x) => x.apiKeyName?.toLowerCase())
            .filter(Boolean),
    );
    const privateName = (value) =>
        sensitive(value) || names.has(value.toLowerCase());
    doc.collections = source.collections.map(({ name, id, icon }) => ({
        name,
        id,
        ...(icon ? { icon } : {}),
    }));
    const clean = (fields) =>
        fields.map((f) => {
            const masked =
                privateName(f.name) ||
                f.isMasked ||
                f.value.includes("secret:");
            const value = masked || f.fileTextName ? "" : f.value;
            return {
                name: f.name,
                id: f.id,
                value,
                enabled: masked ? false : f.enabled,
                ...(f.isMasked != null ? { isMasked: f.isMasked } : {}),
                ...(f.fileTextName ? { fileTextName: "Reselect file" } : {}),
            };
        });
    const masks = new Set(
        source.environments.flatMap((e) =>
            e.variables.filter((v) => v.isMasked).map((v) => v.name),
        ),
    );
    doc.environments = structuredClone(
        source.environments.filter((e) => e.isLocalOnly === false),
    );
    for (const e of doc.environments) {
        if (
            e.parentID &&
            !doc.environments.some((parent) => parent.id === e.parentID)
        ) {
            delete e.parentID;
            e.followsWorkspaceDefault = false;
        }
        e.variables = clean(
            e.variables.map((f) =>
                masks.has(f.name) ? { ...f, isMasked: true } : f,
            ),
        );
    }
    doc.requests = source.requests.map((r) => {
        if (
            /^[^/?#]*:\/\/[^/?#]*@/.test(r.url) ||
            [
                ...new URLSearchParams(
                    r.url.split("?").slice(1).join("?").split("#")[0],
                ).keys(),
            ].some(privateName)
        )
            throw Error("Remove embedded credentials before syncing");
        const copy = structuredClone(r);
        for (const k of [
            "binaryFile",
            "apiLink",
            "preHook",
            "postHook",
            "foreignScripts",
            "authProfileID",
            "tlsProfileID",
            "apiKeyName",
            "apiKeyLocation",
            "inheritsCollectionAuth",
            "webDraft",
        ])
            delete copy[k];
        copy.auth = "None";
        copy.username = "";
        copy.credential = "";
        for (const key of [
            "headers",
            "parameters",
            "pathParameters",
            "formFields",
        ])
            if (copy[key]) copy[key] = clean(copy[key]);
        for (const key of ["graphql", "inactiveGraphQL"])
            if (copy[key]) {
                delete copy[key].schemaSnapshot;
                delete copy[key].schemaEndpoint;
                copy[key].introspectOnEndpointChange = false;
            }
        const maskedRows = new Set(
            (copy.formFields || []).filter((f) => f.isMasked).map((f) => f.id),
        );
        for (const part of copy.multipartParts || []) {
            delete part.file;
            if (part.kind === "File" || part.fileTextName) {
                part.value = "";
                part.filename = "";
            }
            if (part.fileTextName) part.fileTextName = "Reselect file";
            if (
                part.isMasked ||
                maskedRows.has(part.id) ||
                privateName(part.name) ||
                part.value.includes("secret:")
            ) {
                part.value = "";
                part.enabled = false;
            }
            // Desktop records paired masks on the form field with the same ID.
            // MultipartPart has no isMasked key in the common Codable representation.
            delete part.isMasked;
        }
        return copy;
    });
    if (JSON.stringify(doc).includes("secret:"))
        throw Error("Remove private references before syncing");
    return check(doc);
}
// Distinguish a refusal from the relay itself from a target response
// inside a successful relay envelope. Never retain a failed response body.
export class RelayError extends Error {
    constructor(status) {
        super("Relay returned HTTP " + status + ".");
        this.status = status;
    }
}

// Only an explicit review or a new sign-in can resolve these failures.
class ReviewRequired extends Error {}

export async function call(
    path,
    key,
    method = "GET",
    headers = {},
    body,
    signal,
) {
    const response = await fetch("/v1/" + path, {
        method,
        headers: {
            ...headers,
            Authorization: "Bearer " + key,
            "X-Rill-Build": rillBuild,
        },
        body,
        redirect: "error",
        credentials: "omit",
        cache: "no-store",
        signal,
    });
    if (path === "send" && !response.ok) throw new RelayError(response.status);
    if (response.status === 401 || response.status === 403)
        throw new ReviewRequired(
            "Access denied. Verify your invitation or sign in again.",
        );
    if (response.status === 426)
        throw new ReviewRequired(
            "An update is required to sync. Reload the app when online.",
        );
    if (response.status === 412)
        throw new ReviewRequired(
            "Newer server edits found. Review before syncing.",
        );
    if (!response.ok && response.status !== 304)
        throw Error(
            "Sync unavailable (" + response.status + "). Try again later.",
        );
    return response;
}
async function fingerprint(source) {
    return Array.from(
        new Uint8Array(
            await crypto.subtle.digest("SHA-256", encoder.encode(source)),
        ),
    ).join(".");
}
function tagOf(response) {
    const tag = response.headers.get("etag");
    if (!/^"[a-f0-9]{32}"$/.test(tag)) throw Error("Missing server revision");
    return tag;
}

// The decoded stream may exceed Content-Length, or have no declared size at all.
// Bound both bytes and bookkeeping even when a response arrives in tiny chunks.
async function boundedBytes(response, maximum, label) {
    if (Number(response.headers.get("Content-Length")) > maximum) {
        await response.body?.cancel();
        throw Error(label + " exceeds limit");
    }
    if (!response.body) throw Error("Missing " + label.toLowerCase());
    const reader = response.body.getReader();
    let bytes = new Uint8Array(0),
        size = 0;
    try {
        while (true) {
            const { value, done } = await reader.read();
            if (done) return bytes.subarray(0, size);
            if (value.byteLength > maximum - size) {
                await reader.cancel();
                throw Error(label + " exceeds limit");
            }
            const next = size + value.byteLength;
            if (next > bytes.length) {
                const capacity = Math.min(
                    maximum,
                    Math.max(next, bytes.length * 2),
                );
                const larger = new Uint8Array(capacity);
                larger.set(bytes);
                bytes = larger;
            }
            bytes.set(value, size);
            size = next;
        }
    } finally {
        reader.releaseLock();
    }
}

export async function createAccount(invite, signal) {
    const response = await call(
        "accounts",
        invite,
        "POST",
        {},
        undefined,
        signal,
    );
    if (response.status !== 201) throw Error("Account creation failed");
    return decoder.decode(await boundedBytes(response, 43, "Account key"));
}

export async function listSpaces(key, after, signal) {
    const response = await call(
        "spaces",
        key,
        "GET",
        after ? { "X-Rill-After": after } : {},
        undefined,
        signal,
    );
    const text = decoder.decode(
        await boundedBytes(response, 65000, "Space list"),
    );
    const names = text ? text.split("\n") : [];
    const next = response.headers.get("X-Rill-Next");
    if (
        names.length > 1000 ||
        names.some(
            (n, index) =>
                !/^[A-Za-z0-9_-]{1,64}$/.test(n) ||
                n <= (index ? names[index - 1] : after || ""),
        ) ||
        (next !== null && next !== names.at(-1))
    )
        throw Error("Invalid space list");
    return { names, next };
}

// Local saved settings need the same review as in-memory secrets and files.
function privateSettings({ authDefaults, document }) {
    const privateValue = (f) => f.value && (f.isMasked || sensitive(f.name));
    const groups = [
        "headers",
        "parameters",
        "pathParameters",
        "formFields",
        "multipartParts",
    ];
    return (
        Object.values(authDefaults).some((c) => c.auth !== "None") ||
        document.requests.some(
            (r) =>
                r.auth !== "None" ||
                groups.some((k) => r[k]?.some(privateValue)),
        ) ||
        document.environments.some((e) =>
            e.variables.some(
                (f) => privateValue(f) || (f.value && e.isLocalOnly !== false),
            ),
        )
    );
}

export class Sync {
    constructor(s, key, name, onChange) {
        if (
            !/^[A-Za-z0-9_-]{1,64}$/.test(name) ||
            !/^[A-Za-z0-9_-]{43}$/.test(key)
        )
            throw Error("Invalid space or key");
        this.s = s;
        this.key = key;
        this.name = name;
        this.onChange = onChange;
        this.path = "spaces/" + name;
        this.live = false;
        this.busy = false;
        this.controller = new AbortController();
    }
    pause() {
        this.live = false;
        clearTimeout(this.timer);
        this.listener?.abort();
        this.transfer?.abort();
    }
    resume() {
        if (!this.controller.signal.aborted && this.s.sync && this.s.live) {
            this.live = true;
            this.schedule(100);
        }
    }
    stop() {
        this.pause();
        this.controller.abort();
    }
    async connect(signal = this.controller.signal) {
        const response = await call(
            "account",
            this.key,
            "GET",
            {},
            undefined,
            signal,
        );
        if (response.status !== 204) throw Error("Account verification failed");
        const identity = await fingerprint(
            "link/" + this.name + "/" + this.key,
        );
        signal.throwIfAborted();
        this.controller.signal.throwIfAborted();
        this.identity = identity;
    }
    // The owner must still be presenting this sign-in after verification.
    activate() {
        this.controller.signal.throwIfAborted();
        if (!this.identity) throw Error("Sign in before syncing");
        if (this.s.sync?.identity !== this.identity) {
            this.s.sync = null;
            delete this.s.live;
        }
        this.state("Connected. Review the first transfer.");
    }
    state(message) {
        this.onChange(message);
    }
    async deleteAccount(signal = this.controller.signal) {
        const response = await call(
            "account",
            this.key,
            "DELETE",
            {},
            undefined,
            signal,
        );
        if (response.status !== 204) throw Error("Account deletion failed");
    }
    async confirm(tag, signal = this.controller.signal) {
        const res = await call(
            this.path,
            this.key,
            "GET",
            { "If-None-Match": tag },
            undefined,
            signal,
        );
        if (res.status !== 304 || tagOf(res) !== tag)
            throw new ReviewRequired("The server changed. Review again.");
    }
    async read(signal = this.controller.signal) {
        const response = await call(
            this.path,
            this.key,
            "GET",
            {},
            undefined,
            signal,
        );
        if (response.status === 204) return null;
        const doc = await envelope(
            this.key,
            this.name,
            await boundedBytes(response, limit + 33, "Snapshot"),
            false,
        );
        return { tag: tagOf(response), doc };
    }
    async remember(tag, doc, signal = this.controller.signal) {
        const hash = await fingerprint(JSON.stringify(doc));
        signal.throwIfAborted();
        this.controller.signal.throwIfAborted();
        this.s.sync = { tag, identity: this.identity, hash, name: this.name };
        this.state("Synced");
    }
    async send(doc, tag, signal = this.controller.signal) {
        if (
            !doc.collections.length &&
            !doc.requests.length &&
            !doc.environments.length
        )
            throw Error("Save a request or collection before publishing");
        const response = await call(
            this.path,
            this.key,
            "PUT",
            tag ? { "If-Match": tag } : { "If-None-Match": "*" },
            await envelope(this.key, this.name, doc, true),
            signal,
        );
        await this.remember(tagOf(response), doc, signal);
    }
    async receive(remote, automatic = false) {
        // Preserve an independent recovery copy before replacing any saved content.
        const s = this.s,
            prior = s.document,
            doc = structuredClone(remote.doc);
        // Never reattach credentials or files to requests received from another client.
        // A change of variables alone can silently redirect an unchanged request URL.
        if (automatic && (this.isPrivate?.() || privateSettings(s)))
            throw new ReviewRequired(
                "Review server edits before replacing private settings.",
            );
        const ids = new Set(
            [...doc.requests, ...doc.environments, ...doc.collections].map(
                (i) => i.id,
            ),
        );
        if (s.drafts.some((r) => ids.has(r.id)))
            throw new ReviewRequired("A draft has a conflicting identity");
        for (const e of prior.environments)
            if (e.isLocalOnly !== false) {
                if (ids.has(e.id))
                    throw new ReviewRequired(
                        "A private environment has a conflicting identity",
                    );
                doc.environments.push(structuredClone(e));
            }
        for (const env of doc.environments)
            if (env.isLocalOnly === false) {
                const old = prior.environments.find((e) => e.id === env.id);
                for (const [i, f] of env.variables.entries()) {
                    const local = old?.variables.find((v) => v.id === f.id);
                    if (
                        local &&
                        (local.isMasked || sensitive(local.name)) &&
                        local.name === f.name
                    )
                        env.variables[i] = { ...local, enabled: false };
                }
            }
        for (const r of doc.requests) {
            const old = prior.requests.find((item) => item.id === r.id);
            if (old) {
                for (const group of [
                    "headers",
                    "parameters",
                    "formFields",
                    "pathParameters",
                ])
                    for (const [index, f] of (r[group] || []).entries()) {
                        const existing = old[group]?.find(
                            (v) => v.id === f.id && v.name === f.name,
                        );
                        if (
                            existing &&
                            (existing.isMasked || sensitive(existing.name))
                        )
                            r[group][index] = { ...existing, enabled: false };
                    }
            }
        }
        if (doc.environments.some((e) => e.id === prior.selectedEnvironmentID))
            doc.selectedEnvironmentID = prior.selectedEnvironmentID;
        const checked = check(doc);
        if (
            s.drafts.some(
                (d) =>
                    d.collectionID &&
                    !doc.collections.some((c) => c.id === d.collectionID),
            )
        )
            throw new ReviewRequired(
                "Move drafts out of removed collections before syncing.",
            );
        this.controller.signal.throwIfAborted();
        s.recovery = {
            document: prior,
            authDefaults: s.authDefaults,
            when: Date.now(),
        };
        s.authDefaults = {};
        s.schemas = {};
        this.beforeReplace?.();
        s.document = checked;
        s.tabs = s.tabs.filter(
            (id) =>
                id === "space" ||
                ids.has(id) ||
                s.drafts.some((r) => r.id === id),
        );
        if (!s.tabs.includes(s.active)) {
            s.active = "space";
            if (!s.tabs.includes("space")) s.tabs.unshift("space");
        }
        await this.remember(remote.tag, portable(s));
        this.onChange("Server edits applied", true);
    }
    schedule(delay = 500) {
        clearTimeout(this.timer);
        if (this.live) this.timer = setTimeout(() => this.refresh(), delay);
    }
    requireReview(error) {
        if (!(error instanceof ReviewRequired)) return false;
        this.pause();
        this.s.live = false;
        this.state(error.message);
        return true;
    }
    async refresh() {
        if (!this.live || this.controller.signal.aborted) return;
        if (this.busy) {
            this.schedule();
            return;
        }
        this.busy = true;
        const transfer = new AbortController();
        this.transfer = transfer;
        try {
            const link = this.s.sync;
            if (!link) throw new ReviewRequired("Review the first transfer");
            const doc = portable(this.s),
                serialized = JSON.stringify(doc);
            const dirty = (await fingerprint(serialized)) !== link.hash;
            const remote = await this.read(transfer.signal);
            transfer.signal.throwIfAborted();
            if (!this.live || this.s.sync !== link) return;
            if (!remote || remote.tag !== link.tag) {
                if (
                    !remote ||
                    dirty ||
                    serialized !== JSON.stringify(portable(this.s))
                ) {
                    throw new ReviewRequired(
                        "Conflict. Review both copies in Sync.",
                    );
                }
                await this.receive(remote, true);
            } else if (dirty) await this.send(doc, link.tag, transfer.signal);
            transfer.signal.throwIfAborted();
            this.listener?.abort();
            const watch = new AbortController();
            this.listener = watch;
            call(
                "events/" + this.name,
                this.key,
                "GET",
                { "If-None-Match": this.s.sync.tag },
                undefined,
                watch.signal,
            )
                .then(() => {
                    if (!watch.signal.aborted) this.schedule(30);
                })
                .catch((error) => {
                    if (!watch.signal.aborted && !this.requireReview(error))
                        this.schedule(3000);
                });
        } catch (error) {
            if (!transfer.signal.aborted && !this.requireReview(error)) {
                this.schedule(5000);
                this.state(error.message);
            }
        } finally {
            this.transfer = null;
            this.busy = false;
        }
    }
}
