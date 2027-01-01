import {
    rillVersion,
    rillBuild,
    localSnapshot,
    SessionCredentials,
    variableAt,
    variableEdit,
    copiedRequest,
    addressAction,
    transferFinding,
    independentForm,
    mirrorForm,
    schemaIdentity,
    editorBase,
    freshPage,
} from "./model.js";
import {
    uuid,
    field,
    request,
    space,
    check,
    environmentParent,
    setEnvironmentParent,
    list,
    values,
    changeBody,
    urlParts,
    prepare,
    openLibrary,
    sensitive,
} from "./model.js";
import {
    Sync,
    RelayError,
    call,
    createAccount,
    listSpaces,
    portable,
} from "./sync.js";

const versionLabel = `Rill Web ${rillVersion} · build ${rillBuild}`;
const $ = (id) => document.getElementById(id);
const dialog = document.querySelector("dialog"),
    modal = $("modal");
const secrets = new SessionCredentials(),
    files = new Map(),
    responses = new Map();
let library,
    s,
    client,
    syncOperation,
    statusTimer,
    activeAbort,
    filter = "",
    displayedTab,
    editing = "Body",
    view = "Body",
    pending = false;
const selected = () => list(s).find((r) => r.id === s.active);
const report = (error) => {
    const message = error?.message || String(error);
    if (dialog.open) {
        $("problem").textContent = message;
        return;
    }
    clearTimeout(statusTimer);
    $("notice").hidden = false;
    $("notice").textContent = message;
    statusTimer = setTimeout(() => ($("notice").hidden = true), 7000);
};
const attempt =
    (fn) =>
    async (...args) => {
        try {
            await fn(...args);
        } catch (error) {
            report(error);
        }
    };
function el(tag, cls, ...children) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    node.append(...children.filter((x) => x !== undefined && x !== null));
    return node;
}
const row = (...items) => el("div", "row", ...items),
    buttons = (...items) => el("div", "buttons", ...items);
const p = (text) => el("p", "", text),
    heading = (text) => el("h3", "", text);
function button(label, fn, cls = "", title = label) {
    const b = el("button", cls, label);
    b.type = "button";
    b.title = title;
    b.setAttribute("aria-label", title);
    b.onclick = attempt(fn);
    return b;
}
function input(label, value, fn, type = "text", cls = "") {
    const node = el(type === "textarea" ? "textarea" : "input", cls);
    if (type !== "textarea") node.type = type;
    node.placeholder = label;
    node.setAttribute("aria-label", label);
    node.autocomplete = "off";
    node.spellcheck = false;
    if (type === "checkbox") {
        node.checked = value;
        node.onchange = attempt(() => fn(node.checked));
    } else if (type === "file")
        node.onchange = attempt(() => fn(node.files[0]));
    else {
        node.value = value ?? "";
        node.oninput = attempt(() => fn(node.value));
    }
    return node;
}
const tick = (name, checked, fn) =>
    el("label", "", input(name, checked, fn, "checkbox"), name);
const label = (text, field) => el("label", "column", text, field);
function select(label, items, value, fn) {
    const node = el("select");
    node.setAttribute("aria-label", label);
    for (const item of items) {
        const [id, name] = Array.isArray(item) ? item : [item, item];
        node.add(new Option(name, id, false, id === value));
    }
    node.onchange = attempt(() => fn(node.value));
    return node;
}
function tabs(items, value, fn) {
    return el(
        "div",
        "subtabs",
        ...items.map((name) =>
            button(name, () => fn(name), name === value ? "active" : ""),
        ),
    );
}
function show(name, ...content) {
    cancelSyncOperation();
    $("title").textContent = name;
    $("problem").textContent = "";
    modal.replaceChildren(...content);
    if (!dialog.open) dialog.showModal();
}
function save(sync = true) {
    if (sync) client?.schedule();
    return library.save().catch((err) => {
        client?.stop();
        $("status").textContent = "Save failed";
        report(err);
        throw err;
    });
}
const change = () => {
    save().catch(() => {});
};
function refresh() {
    change();
    render();
}
function updateActive(id) {
    if (!s.tabs.includes(id)) s.tabs.push(id);
    s.active = id;
    s.closed = s.closed.filter((x) => x !== id);
    document.querySelector("aside").classList.remove("visible");
}
function open(id) {
    updateActive(id);
    refresh();
}
function closeTab(id) {
    if (!s.tabs.includes(id)) return;
    s.closed = [id, ...s.closed.filter((x) => x !== id)].slice(0, 25);
    s.tabs = s.tabs.filter((x) => x !== id);
    if (!s.tabs.length) s.tabs = ["space"];
    if (s.active === id) s.active = s.tabs.at(-1);
    refresh();
}
function copyRequest(r, asDraft = true, url = null) {
    const draft = copiedRequest(r, asDraft, url);
    if (asDraft) s.drafts.push(draft);
    else s.document.requests.push(draft);
    open(draft.id);
}
function newRequest(url = "", collectionID) {
    const r = request();
    r.url = url;
    if (collectionID) r.collectionID = collectionID;
    s.drafts.push(r);
    open(r.id);
    $("url").focus();
}
function saveRequest(r) {
    let target = r.collectionID || "";
    const name = input("Request name", r.name, () => {});
    const menu = select(
        "Collection",
        [["", "Unfiled"], ...s.document.collections.map((c) => [c.id, c.name])],
        target,
        (id) => (target = id),
    );
    show(
        "Save request",
        label("Name", name),
        label("Collection", menu),
        button(
            "Save",
            () => {
                r.name = name.value.trim() || "Untitled request";
                if (target) r.collectionID = target;
                else delete r.collectionID;
                if (s.drafts.includes(r)) {
                    s.drafts = s.drafts.filter((x) => x !== r);
                    s.document.requests.push(r);
                }
                dialog.close();
                refresh();
            },
            "primary",
        ),
    );
}
function clearPrivate() {
    displayedTab = undefined;
    secrets.clear();
    files.clear();
    responses.clear();
}
function switchSpace(i) {
    cancelSyncOperation();
    client?.stop();
    client = null;
    activeAbort?.abort();
    clearPrivate();
    library.data.active = i;
    s = library.data.spaces[i];
    $("status").textContent = "Saved locally";
    filter = "";
    $("find").value = "";
    refresh();
}
function named(title, def, fn) {
    const name = input("Name", def, () => {});
    show(
        title,
        label("Name", name),
        button(
            "Continue",
            () => {
                const val = name.value.trim();
                if (!val || val.length > 220)
                    throw Error("Enter a name up to 220 characters.");
                dialog.close();
                fn(val);
            },
            "primary",
        ),
    );
    name.focus();
    name.select();
}
function makeCollection() {
    named("New collection", "New collection", (name) => {
        const group = { id: uuid(), name };
        s.document.collections.push(group);
        open(group.id);
    });
}
function displayLibrary() {
    const lib = $("library");
    const item = (id, name, cls = "") =>
        button(name, () => open(id), cls + (id === s.active ? " active" : ""));
    lib.replaceChildren(
        item("space", "⌂  Space & environments"),
        button("＋  New collection", makeCollection),
    );
    function group(name, requests, id) {
        if (id) lib.append(item(id, "▾  " + name));
        else lib.append(heading(name));
        for (const r of requests) {
            if (
                filter &&
                !(r.name + " " + r.url + " " + r.method)
                    .toLowerCase()
                    .includes(filter)
            )
                continue;
            const b = item(r.id, r.name, "request");
            b.prepend(
                el(
                    "span",
                    "method " + (r.method === "POST" ? "post" : ""),
                    r.method,
                ),
            );
            lib.append(b);
        }
    }
    group("Drafts", s.drafts);
    lib.append(heading("Collections"));
    for (const c of s.document.collections)
        group(
            c.name,
            s.document.requests.filter((r) => r.collectionID === c.id),
            c.id,
        );
    group(
        "Unfiled",
        s.document.requests.filter((r) => !r.collectionID),
    );
}
function render() {
    const spaces = select(
        "Space",
        library.data.spaces.map((x, i) => [String(i), x.name]),
        String(library.data.active),
        (v) => switchSpace(Number(v)),
    );
    spaces.id = "spaces";
    $("spaces").replaceWith(spaces);
    function name(id) {
        return id === "space"
            ? s.name
            : [...list(s), ...s.document.collections].find((x) => x.id === id)
                  ?.name;
    }
    s.tabs = s.tabs.filter((id) => name(id) != null);
    if (!s.tabs.includes(s.active)) updateActive("space");
    // Closing a tab, importing and restoring a workspace can all change the selection.
    if (displayedTab !== s.active) {
        displayedTab = s.active;
        editing = "Body";
        view = "Body";
    }
    $("tabs").replaceChildren(
        ...s.tabs.map((id) =>
            el(
                "div",
                "row" + (s.active === id ? " active" : ""),
                button(name(id), () => open(id)),
                button("×", () => closeTab(id), "", "Close " + name(id)),
            ),
        ),
    );
    $("tabs")
        .querySelector(".active")
        ?.scrollIntoView({ block: "nearest", inline: "nearest" });
    displayLibrary();
    const editor = $("editor");
    editor.replaceChildren();
    if (s.active === "space") return renderSpace(editor);
    const group = s.document.collections.find((c) => c.id === s.active);
    if (group) return collection(editor, group);
    renderRequest(editor, selected());
}
function moveCollection(c) {
    const destinations = library.data.spaces.filter((x) => x !== s);
    if (!destinations.length) throw Error("Create another space first");
    let target = destinations[0];
    const choice = select(
        "Move to space",
        destinations.map((t) => [t.id, t.name]),
        target.id,
        (id) => (target = destinations.find((t) => t.id === id)),
    );
    show(
        "Move collection",
        choice,
        p(
            "Saved requests move with the collection. Drafts stay here. Re-enter credentials, reselect files and review environment references in the destination. Automatic sync will pause in both spaces.",
        ),
        button(
            "Move collection",
            async () => {
                if (pending || client?.busy)
                    throw Error("Wait for the current transfer");
                const group = { ...structuredClone(c), id: uuid() };
                const moved = s.document.requests.filter(
                    (r) => r.collectionID === c.id,
                );
                const ids = new Set([c.id, ...moved.map((r) => r.id)]);
                target.document.collections.push(group);
                for (const r of moved)
                    target.document.requests.push({
                        ...copiedRequest(r, false),
                        name: r.name,
                        collectionID: group.id,
                    });
                if (s.authDefaults[c.id])
                    target.authDefaults[group.id] = {
                        ...s.authDefaults[c.id],
                        id: group.id,
                    };
                for (const r of s.drafts)
                    if (r.collectionID === c.id) {
                        if (r.inheritsCollectionAuth !== false) {
                            r.auth = "None";
                            r.username = "";
                            secrets.delete(r.id);
                        }
                        delete r.collectionID;
                    }
                s.document.collections = s.document.collections.filter(
                    (x) => x !== c,
                );
                s.document.requests = s.document.requests.filter(
                    (r) => !ids.has(r.id),
                );
                for (const id of ids) {
                    delete s.schemas[id];
                    secrets.delete(id);
                    responses.delete(id);
                    files.delete(id);
                }
                for (const r of moved)
                    for (const part of r.multipartParts || [])
                        files.delete(part.id);
                delete s.authDefaults[c.id];
                s.tabs = s.tabs.filter((id) => !ids.has(id));
                s.closed = s.closed.filter((id) => !ids.has(id));
                s.live = false;
                target.live = false;
                client?.pause();
                updateActive("space");
                await save(false);
                dialog.close();
                render();
            },
            "primary",
        ),
    );
}
function collection(editor, c) {
    const panel = el("div", "panel");
    editor.append(panel);
    const requests = s.document.requests.filter((r) => r.collectionID === c.id);
    panel.append(
        heading("Collection"),
        el("h1", "", c.name),
        buttons(
            button("New request", () => newRequest("", c.id), "primary"),
            button("Move to space…", () => moveCollection(c)),
            button("Rename", () =>
                named("Rename collection", c.name, (name) => {
                    c.name = name;
                    refresh();
                }),
            ),
            button("Duplicate", () => {
                const copy = { ...c, id: uuid(), name: c.name + " copy" };
                s.document.collections.push(copy);
                for (const r of requests)
                    s.document.requests.push({
                        ...copiedRequest(r, false),
                        name: r.name,
                        collectionID: copy.id,
                    });
                if (s.authDefaults[c.id])
                    s.authDefaults[copy.id] = {
                        ...s.authDefaults[c.id],
                        id: copy.id,
                    };
                open(copy.id);
            }),
            button("Delete", () => {
                if (
                    !confirm(
                        "Delete collection and move its requests to Unfiled?",
                    )
                )
                    return;
                for (const r of list(s))
                    if (r.collectionID === c.id) {
                        if (r.inheritsCollectionAuth !== false) {
                            r.auth = "None";
                            r.username = "";
                            secrets.delete(r.id);
                        }
                        delete r.collectionID;
                    }
                s.document.collections = s.document.collections.filter(
                    (x) => x !== c,
                );
                delete s.authDefaults[c.id];
                secrets.delete(c.id);
                closeTab(c.id);
            }),
        ),
        heading("Default authentication"),
        auth(
            (s.authDefaults[c.id] ||= { id: c.id, auth: "None", username: "" }),
            true,
        ),
        heading(requests.length + " requests"),
    );
    for (const r of requests)
        panel.append(
            row(
                button(r.method + "  " + r.name, () => open(r.id)),
                p(r.url),
            ),
        );
}
function auth(r, collection = false) {
    const box = el("div", "stack");
    if (!collection && r.collectionID) {
        box.append(
            tick(
                "Inherit collection authentication",
                r.inheritsCollectionAuth !== false,
                (enabled) => {
                    r.inheritsCollectionAuth = enabled;
                    refresh();
                },
            ),
        );
        if (r.inheritsCollectionAuth !== false) {
            box.append(button("Edit collection", () => open(r.collectionID)));
            return box;
        }
    }
    box.append(
        select(
            "Authentication",
            ["None", "Basic", "Bearer token", "API key"],
            r.auth,
            (value) => {
                r.auth = value;
                secrets.delete(r.id);
                refresh();
            },
        ),
    );
    if (r.auth === "None") return box;
    if (r.auth === "Basic")
        box.append(
            label(
                "Username",
                input("Username", r.username, (v) => {
                    r.username = v;
                    change();
                }),
            ),
        );
    if (r.auth === "API key")
        box.append(
            row(
                input("Key name", r.apiKeyName, (v) => {
                    r.apiKeyName = v;
                    change();
                }),
                select(
                    "Location",
                    ["Header", "Query"],
                    r.apiKeyLocation || "Header",
                    (v) => {
                        r.apiKeyLocation = v;
                        change();
                    },
                ),
            ),
        );
    box.append(
        label(
            "Credential",
            input(
                "Credential",
                secrets.get(r.id),
                (v) => secrets.set(r.id, v),
                "password",
            ),
        ),
        p(
            "Credentials stay in memory. Re-enter after switching spaces or reloading.",
        ),
    );
    return box;
}

function eachField(s, fn) {
    const seen = new Set();
    function walk(node) {
        if (!node || typeof node !== "object" || seen.has(node)) return;
        seen.add(node);
        for (const [key, value] of Object.entries(node)) {
            if (typeof value === "string" && value.includes("{{"))
                fn(node, key, value);
            else if (value && typeof value === "object") walk(value);
        }
    }
    walk(s.document);
    walk(s.drafts);
}
function renderSpace(editor) {
    const d = s.document,
        panel = el("div", "panel");
    editor.append(panel);
    panel.append(
        heading("Workspace"),
        el("h1", "", s.name),
        buttons(
            button("New request", () => newRequest(), "primary"),
            button("New collection", makeCollection),
            button("Rename", () =>
                named("Rename space", s.name, (v) => {
                    s.name = v;
                    refresh();
                }),
            ),
            button("New space", addSpace),
            button("Duplicate space", () => {
                const copy = structuredClone(s);
                copy.id = uuid();
                copy.name += " copy";
                copy.sync = null;
                delete copy.recovery;
                library.data.spaces.push(copy);
                switchSpace(library.data.spaces.length - 1);
            }),
            button("Clear all drafts", () => {
                if (
                    !s.drafts.length ||
                    !confirm("Delete all unsaved drafts in this space?")
                )
                    return;
                const removed = new Set(s.drafts.map((r) => r.id));
                for (const r of s.drafts) {
                    files.delete(r.id);
                    secrets.delete(r.id);
                    responses.delete(r.id);
                    delete s.schemas[r.id];
                    for (const p of r.multipartParts || []) files.delete(p.id);
                }
                s.drafts = [];
                s.tabs = s.tabs.filter((id) => !removed.has(id));
                s.closed = s.closed.filter((id) => !removed.has(id));
                refresh();
            }),
            button("Reopen closed tab", () => {
                const id = s.closed.find(
                    (id) =>
                        id === "space" ||
                        [...list(s), ...d.collections].some((x) => x.id === id),
                );
                if (!id) throw Error("No closed tabs");
                open(id);
            }),
            button("Remove local space", () => {
                if (library.data.spaces.length < 2)
                    throw Error("Keep at least one space");
                if (confirm("Delete this local space and its drafts?")) {
                    library.data.spaces.splice(library.data.active, 1);
                    switchSpace(0);
                }
            }),
        ),
        p(
            "Requests and drafts save in this browser. Use Sync to review and share saved items across devices.",
        ),
    );
    if (s.recovery)
        panel.append(
            button("Restore previous server copy as a new space", () => {
                const copy = space(
                    "Recovery · " + new Date(s.recovery.when).toLocaleString(),
                );
                copy.document = structuredClone(s.recovery.document);
                copy.authDefaults = structuredClone(
                    s.recovery.authDefaults || {},
                );
                library.data.spaces.push(copy);
                switchSpace(library.data.spaces.length - 1);
            }),
        );
    function defaults() {
        let env = d.environments.find((e) => e.isDefault);
        if (!env) {
            env = {
                id: uuid(),
                name: "Defaults",
                variables: [],
                isDefault: true,
                isLocalOnly: true,
            };
            // Legacy roots used automatic sharing. Explicit standalone roots
            // never opt in when a shared variable is introduced.
            for (const existing of d.environments)
                if (
                    !existing.parentID &&
                    existing.followsWorkspaceDefault == null
                ) {
                    existing.parentID = env.id;
                    existing.followsWorkspaceDefault = true;
                }
            d.environments.unshift(env);
        }
        return env;
    }
    const env = d.environments.find((e) => e.id === d.selectedEnvironmentID);
    panel.append(
        heading("Environments"),
        buttons(
            environments(),
            button("New environment", () =>
                named("New environment", "Development", (name) => {
                    const e = {
                        id: uuid(),
                        name,
                        variables: [],
                        isLocalOnly: true,
                        followsWorkspaceDefault: false,
                    };
                    d.environments.push(e);
                    d.selectedEnvironmentID = e.id;
                    refresh();
                }),
            ),
            button("Defaults", () => {
                d.selectedEnvironmentID = defaults().id;
                refresh();
            }),
        ),
    );
    if (!env) {
        panel.append(
            p(
                "Choose an environment to edit shared variables or use requests without one.",
            ),
        );
        return;
    }
    panel.append(
        buttons(
            tick("Local only", env.isLocalOnly !== false, (v) => {
                env.isLocalOnly = v;
                refresh();
            }),
            button("Rename", () =>
                named("Rename environment", env.name, (name) => {
                    env.name = name;
                    refresh();
                }),
            ),
            button("Duplicate", () => {
                const e = {
                    ...structuredClone(env),
                    id: uuid(),
                    name: env.name + " copy",
                    isDefault: false,
                    isLocalOnly: true,
                };
                e.followsWorkspaceDefault =
                    environmentParent(d, env) === "default";
                for (const f of e.variables) f.id = uuid();
                const names = new Set(
                    d.environments.map((x) => x.name.toLowerCase()),
                );
                for (let n = 2; names.has(e.name.toLowerCase()); n++)
                    e.name = env.name + " copy " + n;
                d.environments.push(e);
                d.selectedEnvironmentID = e.id;
                refresh();
            }),
        ),
    );
    if (!env.isDefault) {
        const base = d.environments.find((e) => e.isDefault);
        panel.append(
            row(
                p("Inheritance"),
                select(
                    "Parent",
                    [
                        ["", "Standalone"],
                        ...(base
                            ? [
                                  [
                                      "default",
                                      "Workspace default (" + base.name + ")",
                                  ],
                              ]
                            : []),
                        ...d.environments
                            .filter((x) => x !== env)
                            .map((x) => [x.id, "Pin to " + x.name]),
                    ],
                    environmentParent(d, env),
                    (id) => {
                        try {
                            setEnvironmentParent(d, env, id);
                        } catch (error) {
                            render();
                            throw error;
                        }
                        refresh();
                    },
                ),
                button("Delete", () => {
                    if (d.environments.some((e) => e.parentID === env.id))
                        throw Error("Change child environments first");
                    if (!confirm("Remove this environment?")) return;
                    d.environments = d.environments.filter((x) => x !== env);
                    delete d.selectedEnvironmentID;
                    refresh();
                }),
            ),
        );
    }
    const vars = values(d),
        all = d.environments.flatMap((e) => e.variables);
    panel.append(
        heading("Variables"),
        p(
            "Use {{name}} in the editor. Backslash escapes a reference. Masking hides values on screen and in sync. Local storage still contains ordinary values.",
        ),
    );
    for (const name of new Set(all.map((f) => f.name))) {
        const masked = all.some((f) => f.name === name && f.isMasked);
        const entry = vars.get(name),
            own = env.variables.find((f) => f.name === name);
        const text = input(
            name,
            own?.value || "",
            (v) => {
                let f = env.variables.find((x) => x.name === name);
                if (!f) {
                    f = field(name);
                    env.variables.push(f);
                }
                f.value = v;
                f.isMasked = masked;
                change();
            },
            masked ? "password" : "text",
        );
        if (!own)
            text.placeholder = entry
                ? masked
                    ? "Inherited ••••"
                    : "Inherited " + entry.value
                : "No value";
        panel.append(
            row(
                button(name, () =>
                    named("Rename variable", name, (next) => {
                        if (next === name) return;
                        if (
                            !/^[\w.-]+$/.test(next) ||
                            all.some((f) => f.name === next)
                        )
                            throw Error("Invalid or duplicate name");
                        for (const f of all) if (f.name === name) f.name = next;
                        eachField(
                            s,
                            (node, key, t) =>
                                (node[key] = t.replace(
                                    /(\\)?\{\{\s*([^{}]+?)\s*\}\}/g,
                                    (token, escape, k) =>
                                        !escape && k === name
                                            ? "{{" + next + "}}"
                                            : token,
                                )),
                        );
                        refresh();
                    }),
                ),
                text,
                tick("Mask", masked, (v) => {
                    for (const f of d.environments.flatMap((e) => e.variables))
                        if (f.name === name) f.isMasked = v;
                    refresh();
                }),
                button("Reset", () => {
                    env.variables = env.variables.filter(
                        (f) => f.name !== name,
                    );
                    refresh();
                }),
                button("Copy reference", () => copy("{{" + name + "}}")),
                button("Definition", () => {
                    const e = d.environments.find((e) =>
                        e.variables.some((v) => v.id === entry?.id),
                    );
                    if (e) {
                        d.selectedEnvironmentID = e.id;
                        refresh();
                    } else throw Error("No active definition");
                }),
            ),
        );
    }
    function addVariable(shared) {
        named(
            shared ? "Add shared variable" : "Add variable",
            "base",
            (name) => {
                if (!/^[\w.-]+$/.test(name) || all.some((f) => f.name === name))
                    throw Error("Invalid or duplicate variable");
                const target = shared ? defaults() : env;
                target.variables.push(field(name));
                refresh();
            },
        );
    }
    panel.append(
        buttons(
            button("＋ Variable", () => addVariable(false)),
            !env.isDefault
                ? button("＋ Shared variable", () => addVariable(true))
                : undefined,
        ),
    );
}
function environments() {
    const d = s.document;
    return select(
        "Environment",
        [["", "No environment"], ...d.environments.map((e) => [e.id, e.name])],
        d.selectedEnvironmentID || "",
        (id) => {
            if (id) d.selectedEnvironmentID = id;
            else delete d.selectedEnvironmentID;
            refresh();
        },
    );
}

async function tools(input) {
    if (!sessionStorage.getItem("allow-tools")) {
        if (
            !confirm(
                "Use RillCore on this workbench server? Selected content will be sent to it for conversion. Only continue if you trust this server. Approval lasts for this tab.",
            )
        )
            throw Error("Conversion cancelled");
        sessionStorage.setItem("allow-tools", "yes");
    }
    const response = await fetch("/v1/tools", {
        method: "POST",
        redirect: "error",
        credentials: "omit",
        headers: { "X-Rill-Tools": "1", "Content-Type": "application/json" },
        body: JSON.stringify(input),
        signal: AbortSignal.timeout(15000),
    });
    if (response.status === 503)
        throw Error(
            "RillCore conversion unavailable. Start the workbench server with --tools pointing to RillCLI.",
        );
    if (!response.ok)
        throw Error(
            "Conversion failed. Check the input format, size and selection.",
        );
    return response.json();
}
function entries(box, fields, mode = "field", r = null) {
    const multipart = mode === "Multipart";
    const paired = r && !independentForm(r) && r.multipartParts && r.formFields;
    const edited = () => {
        if (paired) mirrorForm(r, mode);
        change();
    };
    function draw() {
        box.replaceChildren();
        fields.forEach((f, index) => {
            const line = row(
                tick("Enabled", f.enabled, (v) => {
                    f.enabled = v;
                    edited();
                }),
            );
            const key = input("Name", f.name, (v) => {
                f.name = v;
                const value = line.querySelector("input[placeholder=Value]");
                if (value)
                    value.type =
                        f.isMasked || sensitive(v) ? "password" : "text";
                edited();
            });
            if (mode === "Headers") key.setAttribute("list", "header-names");
            if (mode === "Path") {
                const prior = f.name;
                key.oninput = null;
                key.onchange = attempt(() => {
                    const next = key.value.trim();
                    if (prior === next) return;
                    if (
                        !/^[\w.-]+$/.test(next) ||
                        fields.some((row) => row !== f && row.name === next)
                    ) {
                        key.value = prior;
                        throw Error("Use a unique path name");
                    }
                    const prefix = r.url.split(/[?#]/)[0];
                    r.url =
                        prefix.replace(/\/:([\w.-]+)(?=\/|$)/g, (text, name) =>
                            name === prior ? "/:" + next : text,
                        ) + r.url.slice(prefix.length);
                    f.name = next;
                    refresh();
                });
            }
            line.append(key);
            if (multipart)
                line.append(
                    select(
                        "Part type",
                        ["Text", "JSON", "File"],
                        f.kind,
                        (v) => {
                            if (v === "File" && f.kind !== "File")
                                f.contentType = "application/octet-stream";
                            if (f.kind === "File" && v !== "File")
                                f.contentType =
                                    v === "JSON"
                                        ? "application/json"
                                        : "text/plain";
                            f.kind = v;
                            delete f.file;
                            files.delete(f.id);
                            edited();
                            draw();
                        },
                    ),
                );
            if (f.kind === "File" || f.fileTextName) {
                line.append(
                    input(
                        "File",
                        null,
                        async (file) => {
                            if (!file) return;
                            if (f.fileTextName) {
                                if (file.size > 1048576)
                                    throw Error("Text file exceeds 1 MiB");
                                const text = await file.text();
                                if (!box.isConnected || !fields.includes(f))
                                    return;
                                f.value = text;
                                delete f.fileTextName;
                                edited();
                                draw();
                            } else files.set(f.id, file);
                        },
                        "file",
                    ),
                );
            } else
                line.append(
                    input(
                        "Value",
                        f.value,
                        (v) => {
                            f.value = v;
                            edited();
                        },
                        f.isMasked || sensitive(f.name) ? "password" : "text",
                    ),
                );
            if (mode !== "Path")
                line.append(
                    button(
                        "×",
                        () => {
                            files.delete(f.id);
                            fields.splice(index, 1);
                            edited();
                            draw();
                        },
                        "",
                        "Remove field",
                    ),
                );
            box.append(line);
            if (f.kind === "File")
                box.append(
                    row(
                        input("Filename override", f.filename, (v) => {
                            f.filename = v;
                            change();
                        }),
                        input("Content type", f.contentType, (v) => {
                            f.contentType = v;
                            change();
                        }),
                    ),
                );
        });
        if (mode !== "Path")
            box.append(
                button("＋ Add field", () => {
                    fields.push(
                        multipart
                            ? {
                                  ...field(),
                                  kind: "Text",
                                  filename: "",
                                  contentType: "text/plain",
                              }
                            : field(),
                    );
                    edited();
                    draw();
                    box.querySelectorAll('input[placeholder="Name"]')
                        .item(fields.length - 1)
                        ?.focus();
                }),
            );
        else if (!fields.length)
            box.append(p("Use /:id in the URL to define a path parameter."));
    }
    draw();
}
const copy = (text) =>
    navigator.clipboard.writeText(text).then(() => {
        $("status").textContent = "Copied";
    });
function download(name, content, type = "application/json") {
    const a = el("a");
    a.href = URL.createObjectURL(new Blob([content], { type }));
    a.download = name;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 10000);
}
function links(text, base, r) {
    const box = buttons();
    let count = 0;
    const tokens = new Set(
        text.match(
            /(?:https?:\/\/|(?:^|[\s"'(=])(?:\.{0,2}\/))[^\s"'<>{}]+/gm,
        ) || [],
    );
    for (const token of tokens) {
        if (count >= 50) break;
        try {
            if (/(?:\[|%5b)masked(?:\]|%5d)/i.test(token)) continue;
            const url = new URL(
                token.replace(/^[\s"'(=]/, "").replace(/[),.;]+$/, ""),
                base || undefined,
            );
            if (!/^https?:$/.test(url.protocol) || url.username || url.password)
                continue;
            count++;
            box.append(
                button(
                    url.href.slice(0, 40),
                    () => {
                        const anchor = el("a", "", "Open in browser");
                        anchor.href = url.href;
                        anchor.rel = "noopener noreferrer";
                        anchor.target = "_blank";
                        show(
                            "Link",
                            p(url.href),
                            buttons(
                                anchor,
                                button("Copy", () => copy(url.href)),
                                button("New draft", () => {
                                    dialog.close();
                                    newRequest(url.href);
                                }),
                                button("Duplicate as draft", () => {
                                    dialog.close();
                                    copyRequest(r, true, url.href);
                                }),
                                r.collectionID
                                    ? button("Duplicate in collection", () => {
                                          dialog.close();
                                          copyRequest(r, false, url.href);
                                      })
                                    : null,
                            ),
                        );
                    },
                    "",
                    url.href,
                ),
            );
        } catch {}
    }
    return box;
}
function variableActions(area) {
    const original = area.value,
        position = area.selectionStart;
    const reference = variableAt(original, position);
    const vars = values(s.document);
    function edit(text, start = position, end = area.selectionEnd) {
        if (!area.isConnected || area.value !== original)
            throw Error("The draft changed. Open variable actions again.");
        area.setRangeText(text, start, end, "end");
        area.dispatchEvent(new Event("input"));
        dialog.close();
        area.focus();
    }
    const choices = buttons();
    if (reference) {
        const { name, start, end } = reference;
        choices.append(
            button("Inline value", () =>
                edit(variableEdit(reference, vars), start, end),
            ),
            button("Escape reference", () =>
                edit(variableEdit(reference, vars, true), start, end),
            ),
            button("Go to definition", () => {
                const entry = vars.get(name);
                const env = s.document.environments.find((scope) =>
                    scope.variables.some((f) => f.id === entry?.id),
                );
                if (!env) throw Error("No active definition");
                dialog.close();
                s.document.selectedEnvironmentID = env.id;
                open("space");
            }),
        );
    }
    show(
        "Insert variable",
        reference ? heading(reference.name) : null,
        choices,
        ...[...vars.keys()].map((name) =>
            button(name, () => edit("{{" + name + "}}")),
        ),
        button("Edit variables", () => {
            dialog.close();
            open("space");
        }),
    );
}
function editorTools(area, r) {
    return buttons(
        button("Find & replace", () => search(area)),
        button("Copy", () => copy(area.value)),
        button("Links", () => {
            const base = editorBase(s, r);
            const box = links(area.value, base, r);
            show(
                "Links",
                box.childElementCount ? box : p("No HTTP links found."),
            );
        }),
        button("Insert variable", () => {
            variableActions(area);
        }),
    );
}
function search(area) {
    const pattern = input(
            "Search",
            area.value.slice(area.selectionStart, area.selectionEnd),
            () => {},
        ),
        replacement = input("Replacement", "", () => {});
    let regex = false,
        matchCase = false;
    async function find(replace) {
        if (!pattern.value || pattern.value.length > 2048)
            throw Error("Enter a shorter, non-empty search");
        const source = regex
            ? pattern.value
            : pattern.value.replace(/[.*+?^$()|[\]\\]/g, "\\$&");
        const text = area.value;
        const worker = new Worker("/search.js");
        let timeout;
        try {
            const match = await new Promise((resolve, reject) => {
                timeout = setTimeout(
                    () =>
                        reject(
                            Error(
                                "Search took too long. Try a simpler expression.",
                            ),
                        ),
                    1000,
                );
                worker.onmessage = ({ data }) =>
                    data.error ? reject(Error(data.error)) : resolve(data);
                worker.onerror = () => reject(Error("Search unavailable"));
                worker.postMessage({
                    source,
                    text,
                    regex,
                    matchCase,
                    replace,
                    replacement: replacement.value,
                    start: area.selectionEnd,
                });
            });
            if (
                !dialog.open ||
                !pattern.isConnected ||
                !area.isConnected ||
                area.value !== text
            )
                return;
            dialog.close();
            area.focus();
            if (replace) {
                area.value = match.result;
                area.dispatchEvent(new Event("input"));
            } else area.setSelectionRange(match.start, match.end);
        } finally {
            worker.terminate();
            clearTimeout(timeout);
        }
    }
    show(
        "Search and replace",
        pattern,
        replacement,
        buttons(
            tick("Regular expression", regex, (v) => (regex = v)),
            tick("Match case", matchCase, (v) => (matchCase = v)),
        ),
        buttons(
            button("Find next", () => find(false)),
            button("Replace all", () => find(true)),
        ),
    );
    pattern.focus();
}
function bodyEditor(box, r) {
    const type = r.graphql
        ? "GraphQL"
        : (r.bodyMode ?? (r.body ? "Raw text" : "None"));
    box.append(
        select(
            "Body type",
            [
                "None",
                "Raw text",
                "Form fields",
                "Multipart",
                "Binary file",
                "GraphQL",
            ],
            type,
            (v) => {
                const replace =
                    ["Form fields", "Multipart"].includes(v) &&
                    v !== r.bodyMode &&
                    independentForm(r) &&
                    confirm(
                        "The two form encodings have different saved fields. Replace the destination fields with the other set? Cancel to use the existing saved fields.",
                    );
                changeBody(r, v, replace);
                refresh();
            },
        ),
    );
    if (type === "None")
        box.append(
            p("This request has no body. Choose a body type to start editing."),
        );
    if (type === "Raw text") {
        const area = input(
            "Body",
            r.body,
            (v) => {
                r.body = v;
                change();
            },
            "textarea",
            "large",
        );
        box.append(
            input("Content type", r.contentType, (v) => {
                r.contentType = v;
                change();
            }),
            area,
            buttons(
                button("Format JSON", () => {
                    area.value = JSON.stringify(
                        JSON.parse(area.value),
                        null,
                        2,
                    );
                    area.dispatchEvent(new Event("input"));
                }),
            ),
            editorTools(area, r),
        );
    }
    if (type === "Binary file")
        box.append(
            input(
                "Binary upload",
                null,
                (file) => {
                    if (file) {
                        files.set(r.id, file);
                        r.binaryContentType = file.type;
                        refresh();
                    }
                },
                "file",
            ),
            p(
                files.get(r.id)?.name ||
                    "Choose a local file. Files stay in this tab.",
            ),
        );
    if (["Form fields", "Multipart"].includes(type)) {
        const group = el("div", "stack");
        box.append(group);
        if (
            type === "Form fields" &&
            r.multipartParts?.some((f) => f.kind === "File")
        )
            box.append(
                p(
                    "Files stay in the multipart variant and are omitted from URL-encoded data.",
                ),
            );
        entries(
            group,
            type === "Multipart"
                ? (r.multipartParts ||= [])
                : (r.formFields ||= []),
            type,
            r,
        );
    }
    if (type === "GraphQL") graphEditor(box, r);
}
// Network consent and connection identity stay in this tab. Imported or
// synchronized settings never opt a browser into sending a schema request.
const graphSessions = new WeakMap();
function graphEditor(box, r) {
    const home = s,
        g = r.graphql;
    const state = graphSessions.get(r) || { auto: false };
    graphSessions.set(r, state);
    const query = input(
        "GraphQL query",
        g.query,
        (v) => {
            g.query = v;
            change();
        },
        "textarea",
    );
    const variables = input(
        "Variables",
        g.variables,
        (v) => {
            g.variables = v;
            change();
        },
        "textarea",
    );
    const hint = p(""),
        status = p("");
    const identity = () =>
        JSON.stringify([
            schemaIdentity(home, r, secrets),
            sessionStorage.getItem("server-send"),
        ]);
    const valid = () =>
        s === home && selected() === r && g === r.graphql && box.isConnected;
    const current = (id) => valid() && identity() === id;
    const info = () => {
        const saved = home.schemas[r.id];
        if (!saved) return "No schema loaded";
        return state.api === identity() && state.loaded === saved
            ? "Schema loaded"
            : "Settings changed or restored. Fetch again or confirm the saved schema.";
    };
    const cancel = () => {
        clearTimeout(state.timer);
        state.controller?.abort();
        state.controller = null;
    };
    cancel();
    const rebind = button(
        "Use saved schema with current settings",
        async () => {
            if (!home.schemas[r.id]) throw Error("No saved schema");
            await load(home.schemas[r.id].text, identity());
        },
    );
    const update = () => {
        status.textContent = info();
        rebind.hidden =
            !home.schemas[r.id] ||
            (state.api === identity() && state.loaded === home.schemas[r.id]);
    };
    const minimal = {
        query: "query { __typename }",
        variables: "{}",
        operationName: "",
        introspectOnEndpointChange: false,
    };
    async function load(text, id, controller = null) {
        if (!controller) {
            cancel();
            state.controller = controller = new AbortController();
        }
        if (!current(id) || state.controller !== controller) return;
        // Parsing the schema does not require sending the user's query or variables.
        await tools({ op: "graphql", graphql: minimal, schema: text });
        if (!current(id) || state.controller !== controller) return;
        state.loaded = home.schemas[r.id] = { text };
        state.api = id;
        update();
        await save(false);
    }
    async function introspect() {
        if (!valid()) return;
        cancel();
        const id = identity(),
            controller = new AbortController();
        state.controller = controller;
        status.textContent = "Fetching schema…";
        try {
            const { text } = await tools({ op: "query" });
            if (!current(id) || controller.signal.aborted) return;
            const result = await transfer(
                { ...r, method: "POST", graphql: { ...minimal, query: text } },
                controller,
            );
            if (result.status < 200 || result.status >= 300)
                throw Error("Schema endpoint returned HTTP " + result.status);
            await load(result.text, id, controller);
        } catch (error) {
            if (current(id) && state.controller === controller) {
                status.textContent = "Schema request failed";
                throw error;
            }
        } finally {
            if (state.controller === controller) state.controller = null;
        }
    }
    function observe(force = false) {
        const id = identity();
        if (!force && state.last === id) return;
        cancel();
        state.last = id;
        hint.textContent = "";
        update();
        if (state.auto && r.url.trim() && !$("url")?.rillAction) {
            status.textContent = "Waiting for endpoint edits…";
            state.timer = setTimeout(
                attempt(async () => {
                    if (current(id) && state.auto && state.last === id)
                        await introspect();
                }),
                750,
            );
        }
    }
    async function validate(complete) {
        const id = identity(),
            schema = home.schemas[r.id];
        if (schema && (state.api !== id || state.loaded !== schema))
            throw Error(
                "Confirm the saved schema or fetch again before validating.",
            );
        const cursor = query.selectionStart;
        const before = query.value.slice(0, cursor),
            prefix = before.match(/\w*$/)[0];
        const content = JSON.stringify(g);
        const result = await tools({
            op: "graphql",
            graphql: g,
            schema: schema?.text,
            before: before.slice(0, before.length - prefix.length),
            text: prefix,
            after: query.value.slice(cursor),
        });
        if (
            !current(id) ||
            content !== JSON.stringify(g) ||
            home.schemas[r.id] !== schema
        )
            return;
        hint.textContent =
            result.issues.join("\n") ||
            (schema
                ? "Valid against schema"
                : "Syntax valid. Load a schema for type checks.");
        if (complete) {
            if (!schema) throw Error("Load a schema to complete fields");
            show(
                "Completions",
                buttons(
                    ...result.options.map((name) =>
                        button(name, () => {
                            if (!current(id) || content !== JSON.stringify(g))
                                throw Error("Query changed. Complete again.");
                            query.setRangeText(
                                name,
                                cursor - prefix.length,
                                cursor,
                                "end",
                            );
                            query.dispatchEvent(new Event("input"));
                            dialog.close();
                            query.focus();
                        }),
                    ),
                ),
            );
        }
    }
    query.onkeydown = attempt(async (e) => {
        if (e.ctrlKey && e.code === "Space") {
            e.preventDefault();
            await validate(true);
        }
    });
    box.append(
        query,
        buttons(
            button("Format", async () => {
                const text = g.query;
                const formatted = await tools({ op: "format", text });
                if (valid() && g.query === text) {
                    query.value = formatted.text;
                    query.dispatchEvent(new Event("input"));
                }
            }),
            button("Validate", () => validate(false)),
            button("Complete", () => validate(true)),
            button("Fetch schema", introspect),
        ),
        tick(
            "Fetch automatically after connection changes in this tab",
            state.auto,
            (v) => {
                if (
                    v &&
                    !confirm(
                        "Automatic schema requests send your selected headers and authentication to edited endpoints while GraphQL is visible. Enable for this browser session?",
                    )
                ) {
                    state.auto = false;
                    render();
                    return;
                }
                state.auto = v;
                observe(true);
            },
        ),
        label(
            "Offline introspection JSON",
            input(
                "Schema",
                null,
                async (file) => {
                    if (!file) return;
                    if (file.size > 8388608)
                        throw Error("Schema exceeds 8 MiB");
                    const id = identity();
                    await load(await file.text(), id);
                },
                "file",
            ),
        ),
        status,
        rebind,
        hint,
        label(
            "Operation",
            input("Operation", g.operationName, (value) => {
                g.operationName = value;
                change();
            }),
        ),
        label("Variables", variables),
        button("Format variables", () => {
            variables.value = JSON.stringify(
                JSON.parse(variables.value),
                null,
                2,
            );
            variables.dispatchEvent(new Event("input"));
        }),
        editorTools(query, r),
        editorTools(variables, r),
    );
    box.addEventListener("connection-change", () => observe());
    update();
    observe(state.auto && state.api !== identity());
}
function variableCompletion(event) {
    const node = event.target;
    if (
        !node.matches('#editor input[type="text"],#editor textarea') ||
        node.closest("#response") ||
        node.readOnly
    )
        return;
    $("suggestions")?.remove();
    const prefix = node.value
        .slice(0, node.selectionStart)
        .match(/(?<!\\)\{\{([\w.-]*)$/);
    if (!prefix) return;
    const menu = el("div", "buttons");
    menu.id = "suggestions";
    const finish = (name) => {
        const start = node.selectionStart - prefix[0].length;
        const end =
            node.selectionStart +
            (node.value.slice(node.selectionStart).startsWith("}}") ? 2 : 0);
        node.setRangeText("{{" + name + "}}", start, end, "end");
        menu.remove();
        node.focus();
        node.dispatchEvent(new Event("input"));
    };
    const entries = new Set(
        s.document.environments.flatMap((e) => e.variables.map((f) => f.name)),
    );
    for (const name of [...entries]
        .filter((n) => n.startsWith(prefix[1]))
        .slice(0, 12))
        menu.append(button("{{" + name + "}}", () => finish(name)));
    if (prefix[1] && !entries.has(prefix[1]))
        menu.append(
            button("Define " + prefix[1] + "…", () => {
                const env = s.document.environments.find(
                    (e) => e.id === s.document.selectedEnvironmentID,
                );
                if (!env)
                    throw Error("Select an environment to define variables");
                const value = input("Variable value", "", () => {});
                show(
                    "Define " + prefix[1],
                    p("New definition in " + env.name),
                    value,
                    button(
                        "Define",
                        () => {
                            env.variables.push(field(prefix[1], value.value));
                            dialog.close();
                            finish(prefix[1]);
                            change();
                        },
                        "primary",
                    ),
                );
            }),
        );
    if (menu.childElementCount) node.parentElement.after(menu);
}
function renderRequest(editor, r) {
    const method = input(
        "Method",
        r.method,
        (v) => {
            r.method = v.toUpperCase();
            change();
            displayLibrary();
        },
        "text",
        "verb",
    );
    method.setAttribute("list", "methods");
    let beforeTyping;
    const address = input(
        "URL or description",
        r.url,
        (value) => {
            const action = addressAction(value);
            if (action) {
                // Restore the address and its path rows when a command or
                // explicit prompt opens a separate review.
                if (beforeTyping && r.url !== beforeTyping.url) {
                    r.url = beforeTyping.url;
                    r.pathParameters = beforeTyping.paths;
                    change();
                }
            } else {
                r.url = value;
                urlParts(r);
                change();
            }
            address.rillAction = action;
            if (!pending) submit.textContent = action ? "Review…" : "Send";
            if (editing === "Path" || editing === "Preview") renderInput();
            left.lastElementChild?.dispatchEvent(
                new Event("connection-change"),
            );
        },
        "text",
        "url",
    );
    address.inputMode = "url";
    address.placeholder = "URL, command or ? description";
    address.onfocus = () => {
        beforeTyping = { url: r.url, paths: structuredClone(r.pathParameters) };
    };
    address.onpaste = (e) => {
        const text = e.clipboardData.getData("text");
        if (addressAction(text)?.command) {
            e.preventDefault();
            address.value = text.replace(/\\?\r?\n/g, " ");
            address.dispatchEvent(new Event("input"));
            address.rillAction = { command: text };
        }
    };
    address.id = "url";
    address.onkeydown = attempt((e) => {
        if (e.key === "Escape" && address.rillAction) {
            address.value = r.url;
            address.rillAction = null;
            submit.textContent = "Send";
            return;
        }
        if (e.key === "Enter") {
            e.preventDefault();
            e.stopPropagation();
            return send(r);
        }
    });
    const submit = button(
        pending ? "Cancel" : "Send",
        () => (pending ? activeAbort?.abort() : send(r)),
        "primary",
    );
    const left = el("section", "pane"),
        right = el("section", "pane");
    right.id = "response";
    function renderInput() {
        const box = el("div", "stack");
        left.replaceChildren(
            tabs(
                ["Params", "Path", "Headers", "Auth", "Body", "Preview"],
                editing,
                (name) => {
                    editing = name;
                    renderInput();
                },
            ),
            box,
        );
        if (editing === "Params") entries(box, r.parameters);
        if (editing === "Path") {
            urlParts(r);
            entries(box, r.pathParameters, "Path", r);
        }
        if (editing === "Headers") entries(box, r.headers, "Headers");
        if (editing === "Auth") box.append(auth(r));
        if (editing === "Body") bodyEditor(box, r);
        if (editing === "Preview") preview(box, r);
    }
    const name = input(
        "Request name",
        r.name,
        (value) => {
            r.name = value;
            change();
            displayLibrary();
        },
        "text",
        "name",
    );
    name.onchange = displayLibrary;
    editor.append(
        el(
            "div",
            "bar",
            name,
            environments(),
            button("Save", () => saveRequest(r)),
            button(
                "•••",
                () => {
                    show(
                        "Request actions",
                        buttons(
                            button("Duplicate as draft", () => {
                                dialog.close();
                                copyRequest(r);
                            }),
                            button("Duplicate here", () => {
                                dialog.close();
                                copyRequest(r, false);
                            }),
                            button("AI · Update this tab", () => suggest(r)),
                            button("URL variable actions", () =>
                                variableActions(address),
                            ),
                            button("Delete request", () => {
                                if (!confirm("Delete this request?")) return;
                                dialog.close();
                                s.document.requests =
                                    s.document.requests.filter((x) => x !== r);
                                s.drafts = s.drafts.filter((x) => x !== r);
                                secrets.delete(r.id);
                                files.delete(r.id);
                                responses.delete(r.id);
                                delete s.schemas[r.id];
                                closeTab(r.id);
                            }),
                        ),
                        label(
                            "Timeout in seconds",
                            input(
                                "Timeout",
                                r.timeout,
                                (v) => {
                                    r.timeout = Math.min(
                                        300,
                                        Math.max(1, Number(v) || 30),
                                    );
                                    change();
                                },
                                "number",
                            ),
                        ),
                    );
                },
                "",
                "Request actions",
            ),
        ),
        el(
            "div",
            "bar",
            method,
            address,
            button(
                "✧",
                () => suggest(r, address.rillAction?.prompt || ""),
                "",
                "Describe request in this tab",
            ),
            submit,
        ),
        el("div", "split", left, right),
    );

    renderInput();
    renderResponse(r);
}
function preview(box, r) {
    const complete = button("Complete request…", async () => {
        const home = s,
            original = JSON.stringify(r);
        if (
            !confirm(
                "Read all selected uploads and reveal request credentials, masked variables and private data in this local snapshot? The preview stays in this browser. Copies and exported files may contain secrets.",
            )
        )
            return;
        const snapshot = await localSnapshot(s, r, secrets, files);
        if (
            !box.isConnected ||
            s !== home ||
            selected() !== r ||
            JSON.stringify(r) !== original
        )
            return;
        const { views, message, payload, isBinary } = snapshot;
        const out = el("pre", "", views.HTTP);
        const format = select(
            "Complete preview format",
            Object.keys(views),
            "HTTP",
            (value) => (out.textContent = views[value]),
        );
        show(
            "Complete local request",
            p(
                "Private snapshot. The browser may add transport headers, negotiate another protocol or choose a different multipart boundary when sending.",
            ),
            isBinary
                ? p(
                      "The body is displayed as base64. Export the message or body for the original bytes.",
                  )
                : null,
            !views.cURL ? p("Shell commands are limited to 1 MiB.") : null,
            buttons(
                format,
                button("Copy displayed text", () => copy(out.textContent)),
                button("Export displayed text", () =>
                    download("request.txt", out.textContent, "text/plain"),
                ),
                button("Export HTTP message", () =>
                    download(
                        "request.http",
                        message,
                        "application/octet-stream",
                    ),
                ),
                button("Export body bytes", () =>
                    download("body.bin", payload, "application/octet-stream"),
                ),
            ),
            out,
        );
    });
    try {
        const result = prepare(s, r, secrets, files, true);
        const out = el("pre", "", result.raw);
        const [head, ...rest] = result.raw.split("\n\n");
        const lines = head.split("\n");
        const views = {
            HTTP: result.raw,
            URL: result.url,
            "Request line": lines[0],
            Headers: lines.slice(1).join("\n"),
            Body: rest.join("\n\n"),
            cURL: result.curl,
            HTTPie: result.http,
        };
        let generation = 0;
        const upload =
            !r.graphql && ["Binary file", "Multipart"].includes(r.bodyMode);
        const clients = upload
            ? []
            : [
                  "Python requests",
                  "Python httpx",
                  "Node fetch",
                  "Node axios",
                  "Java HttpClient",
                  "Java OkHttp",
                  "Go net/http",
                  "Rust reqwest",
                  "C# HttpClient",
              ];
        const menu = select(
            "Preview format",
            [...Object.keys(views), ...clients],
            "HTTP",
            async (format) => {
                const id = ++generation;
                if (format in views) {
                    out.textContent = views[format];
                    return;
                }
                out.textContent = "";
                const clean = {
                    ...request(),
                    method: result.method,
                    url: result.url,
                    headers: [...result.headers].map(([k, v]) => field(k, v)),
                };
                if (result.body !== undefined) {
                    clean.body = result.body;
                    clean.bodyMode = "Raw text";
                    clean.contentType =
                        result.headers.get("content-type") || "text/plain";
                }
                const { text } = await tools({
                    op: "snippet",
                    request: clean,
                    format,
                });
                if (generation === id) out.textContent = text;
            },
        );
        box.append(
            buttons(
                menu,
                button("Copy", () => copy(out.textContent)),
                button("Export", () =>
                    download("request.txt", out.textContent, "text/plain"),
                ),
                complete,
            ),
            p(
                "Preview masks recognized credentials and masked variables. Ordinary data stays visible. Browser-managed headers and file bytes are omitted.",
            ),
            upload
                ? p(
                      "Choose Complete request to include selected files in a local snapshot.",
                  )
                : null,
            out,
            links(result.raw, result.url, r),
        );
    } catch (error) {
        box.append(p(error.message), complete);
    }
}

async function readBytes(response, limit) {
    const reader = response.body?.getReader();
    const bytes = [];
    let size = 0;
    if (reader)
        while (true) {
            const { value, done } = await reader.read();
            if (done) break;
            if ((size += value.length) > limit) {
                await reader.cancel();
                throw Error("Response exceeds the size limit");
            }
            bytes.push(value);
        }
    return new Blob(bytes, {
        type:
            response.headers.get("Content-Type") || "application/octet-stream",
    });
}
async function sendViaServer(url, method, headers, body, signal, trace) {
    const target = new URL(url);
    if (!client)
        throw Error("Sign in to Sync to use the optional server connection.");
    const current = client;
    if (
        !confirm(
            "Send the complete request, including credentials and files, through this workspace server to " +
                target.origin +
                "? The operator must approve that exact origin.",
        )
    )
        throw Error("Cancelled");
    const spec = {
        origin: target.origin,
        path: target.pathname + target.search,
        method,
    };
    if (body !== undefined) {
        const encoded = new Response(body, { headers });
        const blob = await encoded.blob();
        if (blob.size > 8 * 1024 * 1024)
            throw Error("Server sending supports up to 8 MiB.");
        spec.body = await file64(blob);
        if (blob.type) headers.set("content-type", blob.type);
    }
    spec.headers = Object.fromEntries(headers);
    if (current !== client || sessionStorage.getItem("server-send") !== "1")
        throw Error("Connection changed");
    signal.throwIfAborted();
    trace.started = true;
    const response = await call(
        "send",
        current.key,
        "POST",
        { "Content-Type": "application/json" },
        JSON.stringify(spec),
        signal,
    );
    const data = await response.json();
    if (
        !Number.isInteger(data.status) ||
        data.status < 100 ||
        data.status > 599
    )
        throw Error("Invalid relay response");
    trace.status = data.status;
    const bytes = Uint8Array.from(atob(data.body), (c) => c.charCodeAt(0));
    const type =
        new Headers(data.headers).get("content-type") ||
        "application/octet-stream";
    const blob = new Blob([bytes], { type });
    return {
        text: await blob.text(),
        blob,
        url,
        status: data.status,
        code: data.code,
        headers: data.headers.map((row) => row.join(": ")).join("\n"),
    };
}
// Capture the path once. A failed attempt can never select the other sender.
function transferTrace() {
    return {
        sender:
            sessionStorage.getItem("server-send") === "1" ? "relay" : "browser",
        started: false,
    };
}
async function transfer(r, controller, trace = transferTrace()) {
    const { url, method, headers, body } = prepare(s, r, secrets, files);
    if (trace.sender === "relay") {
        const start = performance.now(),
            timer = setTimeout(() => controller.abort(), r.timeout * 1000);
        try {
            const result = await sendViaServer(
                url,
                method,
                headers,
                body,
                controller.signal,
                trace,
            );
            return { ...result, ms: Math.round(performance.now() - start) };
        } finally {
            clearTimeout(timer);
        }
    }
    if (["GET", "HEAD"].includes(method) && body !== undefined)
        throw Error(
            "Browsers forbid GET and HEAD bodies. Use Rill for Mac for this request.",
        );
    const start = performance.now(),
        timer = setTimeout(() => controller.abort(), r.timeout * 1000);
    try {
        controller.signal.throwIfAborted();
        trace.started = true;
        const response = await fetch(url, {
            method,
            headers,
            body,
            signal: controller.signal,
            credentials: "omit",
            cache: "no-store",
            referrerPolicy: "no-referrer",
            redirect:
                library.data.redirects &&
                ["GET", "HEAD"].includes(method) &&
                !new URL(url).search &&
                [...headers.keys()].every((k) =>
                    ["accept", "content-type"].includes(k),
                ) &&
                body === undefined
                    ? "follow"
                    : "error",
        });
        trace.status = response.status;
        const blob = await readBytes(response, 8 * 1024 * 1024);
        const text = await blob.text();
        return {
            text,
            blob,
            url: response.url,
            status: response.status,
            code: response.statusText,
            ms: Math.round(performance.now() - start),
            headers: [...response.headers]
                .map(([k, v]) => k + ": " + v)
                .join("\n"),
        };
    } catch (error) {
        if (error.name === "AbortError") throw Error("Cancelled or timed out");
        if (error instanceof TypeError)
            throw Error(
                "Browser could not send this request. Check network access, CORS, TLS and redirect settings. For restricted targets use Rill for Mac.",
            );
        throw error;
    } finally {
        clearTimeout(timer);
    }
}
async function send(r) {
    if (pending) return;
    const action = $("url")?.rillAction || addressAction(r.url);
    if (action?.command) return exchange(false, action.command);
    if (action) return suggest(r, action.prompt);
    const active = s,
        controller = new AbortController();
    activeAbort = controller;
    pending = true;
    const trace = transferTrace();
    render();
    try {
        const result = await transfer(r, controller, trace);
        if (active === s && list(s).includes(r)) {
            responses.set(r.id, {
                ...result,
                finding: transferFinding({ ...trace, complete: true }),
            });
            if (s.active === r.id) view = "Body";
        }
    } catch (error) {
        if (active !== s || !list(s).includes(r)) return;
        if (error instanceof RelayError) trace.relayStatus = error.status;
        // Preserve the previous full response, clearly labelled as earlier.
        responses.set(r.id, {
            ...responses.get(r.id),
            interruption: transferFinding(trace),
        });
        throw error;
    } finally {
        pending = false;
        activeAbort = null;
        render();
    }
}
function findingLabel(finding) {
    const name = finding.sender === "relay" ? "Server relay" : "Browser";
    const label = p(name + " · " + finding.summary);
    label.dataset.finding = finding.code;
    label.dataset.sender = finding.sender;
    label.setAttribute("role", "status");
    return label;
}
function renderResponse(r) {
    const box = $("response"),
        result = responses.get(r.id);
    if (!result) {
        box.append(
            el(
                "div",
                "empty",
                Object.assign(el("img"), { src: "/icon.svg", alt: "" }),
                el("h2", "", pending ? "Waiting for response" : "Response"),
                p(
                    pending
                        ? "Cancel to stop the transfer."
                        : "Send a request with ⌘ Enter or Ctrl Enter.",
                ),
            ),
        );
        return;
    }
    if (result.interruption) {
        box.append(findingLabel(result.interruption));
        if (!result.finding) return;
        box.append(heading("Earlier response"));
    }
    const { status, code, ms, blob, text, headers, url } = result;
    box.append(
        buttons(
            el("strong", status >= 400 ? "bad" : "good", status + " " + code),
            p(ms + " ms · " + blob.size.toLocaleString() + " bytes"),
            findingLabel(result.finding),
            button("Download", () => download("response.bin", blob, blob.type)),
        ),
    );
    const html = blob.type.includes("html"),
        json = blob.type.includes("json");
    const tabsList = [
        "Body",
        "Headers",
        "Raw",
        "Links",
        ...(html ? ["Render"] : []),
    ];
    if (!tabsList.includes(view)) view = "Body";
    const content = el("div", "stack");
    box.append(
        tabs(tabsList, view, (v) => {
            view = v;
            render();
        }),
        content,
    );
    if (view === "Links") {
        content.append(links(headers + "\n" + text, url, r));
        return;
    }
    if (view === "Render") {
        // Render only an isolated, non-executable copy. Prevent all subresource loads.
        const frame = el("iframe");
        frame.title = "Rendered response";
        frame.setAttribute("sandbox", "");
        frame.referrerPolicy = "no-referrer";
        frame.srcdoc =
            "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'\">" +
            text.replace(
                /<\s*(?:meta|base|link|iframe|frame|object|embed|form|script)\b[^>]*>/gi,
                "",
            );
        content.append(
            frame,
            p(
                "Scripts, forms and network resources are blocked. Open a fresh page to interact.",
            ),
        );
        content.append(
            button("Review live page", () => {
                const next = freshPage(url);
                const a = el("a", "", "Open fresh page");
                a.href = next;
                a.target = "_blank";
                a.rel = "noopener noreferrer";
                const target = el("pre", "", next);
                show(
                    "Review live page",
                    p(
                        "This opens a new GET in a regular browser tab. Your browser can send its own cookies and run site scripts. Rill does not replay the captured body or API headers. Inspect the URL for private values.",
                    ),
                    new URL(url).search
                        ? tick("Include original query string", false, (v) => {
                              a.href = freshPage(url, v);
                              target.textContent = a.href;
                          })
                        : null,
                    target,
                    a,
                );
            }),
        );
        return;
    }
    let displayed =
        view === "Headers"
            ? headers
            : view === "Raw"
              ? "HTTP " + status + " " + code + "\n" + headers + "\n\n" + text
              : text;
    if (view === "Body" && json)
        try {
            displayed = JSON.stringify(JSON.parse(text), null, 2);
        } catch {}
    const area = input(
        "Response copy",
        displayed,
        () => {},
        "textarea",
        "large",
    );
    content.append(
        buttons(
            button("Copy", () => copy(area.value)),
            button("Copy response", () =>
                copy(
                    "HTTP " +
                        status +
                        " " +
                        code +
                        "\n" +
                        headers +
                        "\n\n" +
                        text,
                ),
            ),
            button("Find & replace", () => search(area)),
            button("Reset", render),
        ),
        p("Edits affect this copy only."),
    );
    if (view === "Body") {
        let format = html ? "html" : blob.type.includes("xml") ? "xml" : "json";
        const path = input("JSONPath or XPath", "", () => {});
        content.append(
            row(
                select(
                    "Filter type",
                    ["json", "xml", "html"],
                    format,
                    (v) => (format = v),
                ),
                path,
                button("Filter", async () => {
                    area.value = (
                        await tools({
                            op: "filter",
                            format,
                            text,
                            path: path.value,
                        })
                    ).text;
                }),
            ),
        );
    }
    content.append(area, links(area.value, url, r));
}

function appearance() {
    document.documentElement.dataset.theme = library.data.theme || "System";
    document.body.dataset.layout = library.data.layout || "Automatic";
}
function settings() {
    const address = input(
        "Loopback model URL",
        library.data.provider || "",
        () => {},
        "url",
    );
    const model = input(
        "Ollama model (optional)",
        library.data.model || "",
        () => {},
    );
    show(
        "Settings",
        heading("Appearance"),
        row(
            label(
                "Theme",
                select(
                    "Theme",
                    ["System", "Light", "Dark"],
                    library.data.theme || "System",
                    (v) => {
                        library.data.theme = v;
                        appearance();
                        change();
                    },
                ),
            ),
            label(
                "Layout",
                select(
                    "Layout",
                    ["Automatic", "Stacked", "Side by side"],
                    library.data.layout || "Automatic",
                    (v) => {
                        library.data.layout = v;
                        appearance();
                        change();
                    },
                ),
            ),
        ),
        heading("Network"),
        tick(
            "Follow safe read redirects",
            !!library.data.redirects,
            (value) => {
                library.data.redirects = value;
                change();
            },
        ),
        p(
            "Direct browser requests follow browser security and CORS rules. Requests with credentials, custom headers or bodies never follow redirects.",
        ),
        tick(
            "Use server sending for approved targets in this tab",
            sessionStorage.getItem("server-send") === "1",
            (value) => sessionStorage.setItem("server-send", value ? "1" : "0"),
        ),
        p(
            "Requires sign-in and an approved server origin. Review every send. The server sees the complete request, validates HTTPS and never follows redirects.",
        ),
        heading("AI assistance"),
        label("Prompt-only endpoint on 127.0.0.1 or [::1]", address),
        label("Ollama model, or blank for a custom provider", model),
        p(
            "Allow this browser origin on the selected provider. No workspace context accompanies the prompt.",
        ),
        button(
            "Save settings",
            async () => {
                if (address.value) providerURL(address.value);
                library.data.provider = address.value;
                library.data.model = model.value;
                await save(false);
                dialog.close();
            },
            "primary",
        ),
        button("Forget RillCore conversion approval", () =>
            sessionStorage.removeItem("allow-tools"),
        ),
        heading(versionLabel),
        button("Copy version", () => copy(versionLabel)),
        button("Check for updates", async () => {
            const registration =
                await navigator.serviceWorker?.getRegistration();
            if (!registration)
                throw Error(
                    "Offline worker unavailable. Use HTTPS or localhost.",
                );
            await registration.update();
            if (confirm("Reload the latest workbench?")) location.reload();
        }),
    );
}
function providerURL(address) {
    const u = new URL(address);
    if (
        !["127.0.0.1", "[::1]"].includes(u.hostname) ||
        !u.port ||
        u.username ||
        u.password ||
        u.search ||
        u.hash ||
        !/^https?:$/.test(u.protocol)
    )
        throw Error(
            "Choose a numeric loopback HTTP(S) provider with an explicit port",
        );
    return u;
}
function suggest(target, promptText = "") {
    const home = s;
    const description = input(
        "Describe an API request",
        promptText,
        () => {},
        "textarea",
    );
    const output = input("Review generated JSON", "", () => {}, "textarea");
    const original = JSON.stringify(target);
    const generate = button("Generate", async () => {
        if (!library.data.provider)
            throw Error("Configure a local provider in Settings first");
        if (!description.value.trim() || description.value.length > 16000)
            throw Error("Enter a short prompt");
        generate.disabled = true;
        modal.querySelector(".primary").disabled = true;
        const prompt = description.value,
            model = library.data.model;
        try {
            const data = model
                ? {
                      model,
                      prompt:
                          "Return one JSON object containing method, url, name and optional headers, body string and contentType. " +
                          prompt,
                      format: "json",
                      stream: false,
                  }
                : { prompt };
            const response = await fetch(providerURL(library.data.provider), {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                credentials: "omit",
                redirect: "error",
                signal: AbortSignal.timeout(60000),
                body: JSON.stringify(data),
            });
            if (!response.ok)
                throw Error("Provider returned HTTP " + response.status);
            const value = JSON.parse(
                await (await readBytes(response, 1024 * 1024)).text(),
            );
            const encoded =
                typeof value.response === "string"
                    ? value.response
                    : typeof value.content === "string"
                      ? value.content
                      : null;
            output.value = JSON.stringify(
                encoded === null ? value : JSON.parse(encoded),
                null,
                2,
            );
            generate.textContent = "Regenerate";
            generate.setAttribute("aria-label", "Regenerate");
        } finally {
            generate.disabled = false;
            if (modal.contains(generate))
                modal.querySelector(".primary").disabled = false;
        }
    });
    async function apply(replacing) {
        if (generate.disabled || home !== s || !output.value.trim())
            throw Error("Review a complete suggestion first");
        const obj = JSON.parse(output.value);
        if (
            !obj ||
            typeof obj !== "object" ||
            typeof obj.url !== "string" ||
            typeof obj.method !== "string" ||
            ("headers" in obj &&
                (!obj.headers ||
                    typeof obj.headers !== "object" ||
                    Array.isArray(obj.headers)))
        )
            throw Error(
                "Use an object with method, URL and optional header fields",
            );
        const url = new URL(obj.url);
        if (
            !/^https?:$/.test(url.protocol) ||
            url.username ||
            url.password ||
            url.hash ||
            [...url.searchParams.keys()].some(sensitive) ||
            !/^[A-Za-z-]{1,64}$/.test(obj.method || "") ||
            Object.keys(obj).some(
                (k) =>
                    ![
                        "url",
                        "method",
                        "name",
                        "body",
                        "headers",
                        "contentType",
                    ].includes(k),
            ) ||
            JSON.stringify(obj).includes("{{")
        )
            throw Error("Invalid suggestion or sensitive input");
        if (
            ["name", "body", "contentType"].some(
                (k) => k in obj && typeof obj[k] !== "string",
            )
        )
            throw Error("Use plain text fields");
        const r = {
            ...request(),
            inheritsCollectionAuth: false,
            name: obj.name || obj.method + " " + url.hostname,
            url: url.href,
            method: obj.method.toUpperCase(),
            bodyMode: obj.body == null ? "None" : "Raw text",
            contentType: obj.contentType || "application/json",
            body: obj.body || "",
        };
        for (const [k, v] of Object.entries(obj.headers || {})) {
            if (sensitive(k) || typeof v !== "string")
                throw Error("Remove credentials and invalid headers");
            r.headers.push(field(k, v));
        }
        prepare(s, r, secrets, files, true);
        if (replacing) {
            if (selected() !== target || original !== JSON.stringify(target))
                throw Error("The current tab changed");
            if (
                !confirm(
                    "Replace this tab’s request, discarding its headers, credentials, files and checks? This change is saved locally and may sync.",
                )
            )
                return;
            r.id = target.id;
            if (target.collectionID) r.collectionID = target.collectionID;
            const source = s.drafts.includes(target)
                ? s.drafts
                : s.document.requests;
            for (const part of target.multipartParts || [])
                files.delete(part.id);
            files.delete(target.id);
            source[source.indexOf(target)] = r;
            secrets.delete(r.id);
            responses.delete(r.id);
            delete s.schemas[r.id];
        } else s.drafts.push(r);
        updateActive(r.id);
        await save();
        dialog.close();
        render();
    }
    show(
        target ? "Update this tab" : "Draft from description",
        p(
            "Only the prompt goes to the configured model. Review the suggestion before saving.",
        ),
        description,
        generate,
        output,
        button(
            target ? "Apply to current tab" : "Save as draft",
            () => apply(!!target),
            "primary",
        ),
        target ? button("Open as new draft", () => apply(false)) : null,
    );
    description.focus();
}
function file64(file) {
    return new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(reader.result.split(",")[1]);
        reader.onerror = () => reject(reader.error);
        reader.readAsDataURL(file);
    });
}
function exchange(exporting, command = "") {
    const here = s;
    let format = command ? "command" : "httpie",
        selected,
        prepared,
        revision = 0,
        snapshot,
        generated;
    let shape = "Workspace",
        editingData = false;
    const current = () =>
        JSON.stringify([
            s.id,
            s.name,
            s.document,
            s.drafts,
            s.authDefaults,
            s.sync,
        ]);
    function valid(token) {
        return (
            token === revision && s === here && dialog.open && area.isConnected
        );
    }
    function requireUnchanged() {
        if (s !== here || current() !== snapshot || client?.busy || pending)
            throw Error(
                "Workspace or sync state changed. Review again before applying.",
            );
    }
    function invalidate() {
        revision++;
        prepared = null;
        generated = undefined;
        $("problem").textContent = "";
        if (exporting) area.value = "";
    }
    function reset(clear = false) {
        invalidate();
        selected = undefined;
        choices.replaceChildren();
        editingData = false;
        shape = "Workspace";
        if (clear) area.value = "";
        picker.value = "";
    }
    const menu = select(
        "Format",
        exporting
            ? [
                  ["httpie", "HTTPie Desktop"],
                  ["local", "Local backup"],
              ]
            : [
                  ["httpie", "HTTPie Desktop"],
                  ["command", "cURL / HTTPie CLI"],
                  ["postman", "Postman"],
                  ["insomnia", "Insomnia"],
                  ["postman-zip", "Postman ZIP"],
                  ["insomnia-zip", "Insomnia ZIP"],
                  ["local", "Local backup"],
              ],
        format,
        (v) => {
            format = v;
            reset(true);
        },
    );
    const area = input(
        "File or clipboard content",
        command,
        () => reset(),
        "textarea",
    );
    area.readOnly = exporting;
    const choices = el("div", "stack");
    const picker = input(
        "Select file",
        null,
        async (file) => {
            reset(true);
            if (!file) return;
            const token = revision;
            if (file.size > (format === "local" ? 32 : 12) * 1024 * 1024)
                throw Error("Input exceeds the size limit");
            const raw = format.endsWith("-zip")
                ? await file64(file)
                : await file.text();
            if (valid(token)) area.value = raw;
        },
        "file",
    );
    const paste = button("Paste", async () => {
        reset(true);
        const token = revision,
            raw = await navigator.clipboard.readText();
        if (valid(token)) area.value = raw;
    });
    // Never send unselected private items to the conversion service, even for
    // the list of available choices. Mirror HTTPieDesktopDocument's row keys.
    function exportRows() {
        const rows = [],
            groups = new Map(s.document.collections.map((c) => [c.id, c.name]));
        const used = new Set(),
            drafts = new Set(s.drafts.map((r) => r.id));
        for (const r of list(s)) {
            const draft = drafts.has(r.id);
            used.add(r.collectionID);
            rows.push({
                id: r.id.toUpperCase(),
                name:
                    (draft
                        ? "Drafts"
                        : groups.get(r.collectionID) || "Unfiled") +
                    " · " +
                    r.name,
                isPrivate: draft || !r.collectionID,
            });
        }
        for (const e of s.document.environments)
            rows.push({
                id: "environment/" + e.id.toUpperCase(),
                name: "Environments · " + e.name,
                isPrivate: e.isLocalOnly !== false,
            });
        for (const c of s.document.collections)
            if (!used.has(c.id))
                rows.push({
                    id: "empty/" + c.id.toUpperCase(),
                    name: "Empty collections · " + c.name,
                });
        return rows;
    }
    function choose(result) {
        const rows = result.choices,
            selection = el("div", "stack");
        selected = new Set(rows.filter((c) => !c.isPrivate).map((c) => c.id));
        const draw = (visible) => {
            const filtered = rows.filter((c) => visible || !c.isPrivate);
            for (const c of rows)
                if (!visible && c.isPrivate) selected.delete(c.id);
            selection.replaceChildren(
                buttons(
                    button("Select visible", () => {
                        invalidate();
                        for (const c of filtered) selected.add(c.id);
                        draw(visible);
                    }),
                    button("Clear visible", () => {
                        invalidate();
                        selected.clear();
                        draw(visible);
                    }),
                ),
                ...filtered.map((c) =>
                    tick(c.name, selected.has(c.id), (on) => {
                        invalidate();
                        if (on) selected.add(c.id);
                        else selected.delete(c.id);
                    }),
                ),
            );
        };
        choices.replaceChildren(
            p("Choose entries, then run this action again."),
        );
        if (exporting) {
            choices.append(
                select(
                    "Export as",
                    ["Workspace", "Collection", "Automatic"],
                    shape,
                    (v) => {
                        invalidate();
                        shape = v;
                    },
                ),
                tick(
                    "Include Rill editing data for round trips",
                    editingData,
                    (v) => {
                        invalidate();
                        editingData = v;
                    },
                ),
                p(
                    "Editing data includes alternate forms and GraphQL source. Enable it to distinguish saved unfiled requests from drafts on re-import. Workspace with no selected rows exports metadata only.",
                ),
            );
            if (rows.some((c) => c.isPrivate))
                choices.append(
                    tick("Show private items", false, (v) => {
                        invalidate();
                        draw(v);
                    }),
                    p(
                        "Private items include unsaved drafts, unfiled requests and local environments. Review their URLs, fields and bodies before sharing.",
                    ),
                );
        } else {
            if (result.workspaceName)
                choices.append(p("Space · " + result.workspaceName));
            if (result.hasEditingData)
                choices.append(
                    tick(
                        "Restore Rill editing data for unchanged items",
                        false,
                        (v) => {
                            invalidate();
                            editingData = v;
                        },
                    ),
                );
        }
        choices.append(selection);
        draw(false);
    }
    function publicAuth(group, defaults) {
        const a = defaults?.[group.id];
        if (!a) return undefined;
        if (!["Basic", "Bearer token", "API key", "None"].includes(a.auth))
            throw Error("Invalid collection authentication");
        return {
            id: group.id,
            auth: a.auth,
            username: String(a.username || ""),
            apiKeyName: String(a.apiKeyName || ""),
            apiKeyLocation: a.apiKeyLocation === "Query" ? "Query" : "Header",
        };
    }
    function settings(doc, defaults) {
        const result = {};
        for (const group of doc.collections) {
            const value = publicAuth(group, defaults);
            if (value) result[group.id] = value;
        }
        return result;
    }
    function exportInput() {
        const src = s.document;
        const wanted = (r) => selected.has(r.id.toUpperCase());
        const requested = [...src.requests, ...s.drafts].filter(wanted);
        const used = new Set(requested.map((r) => r.collectionID));
        const groups = src.collections.filter(
            (c) =>
                used.has(c.id) || selected.has("empty/" + c.id.toUpperCase()),
        );
        const masked = new Set(
            src.environments.flatMap((e) =>
                e.variables.filter((v) => v.isMasked).map((v) => v.name),
            ),
        );
        const keys = new Set(
            [...list(s), ...Object.values(s.authDefaults)]
                .map((r) => r.apiKeyName?.toLowerCase())
                .filter(Boolean),
        );
        const omitted = (f) =>
            f.isMasked ||
            sensitive(f.name) ||
            keys.has(f.name.toLowerCase()) ||
            f.value.includes("secret:");
        function redact(f) {
            if (omitted(f)) {
                f.value = "";
                f.enabled = false;
            }
            if (f.fileTextName) {
                f.fileTextName = "text.txt";
                f.value = "";
            }
        }
        function clean(source) {
            const r = structuredClone(source);
            r.credential = "";
            if (r.binaryFile)
                r.binaryFile = {
                    path: "upload",
                    fileID: 0,
                    byteCount: 0,
                    modificationDate: 0,
                };
            const query = r.url.split("#", 1)[0].split("?").slice(1).join("?");
            if (
                /^(?:[^:/?#]+:\/\/)?[^/?#]*@/.test(r.url) ||
                [...new URLSearchParams(query).keys()].some(
                    (k) => sensitive(k) || keys.has(k.toLowerCase()),
                )
            )
                throw Error("Remove embedded URL credentials before exporting");
            for (const k of ["graphql", "inactiveGraphQL"])
                if (r[k]) {
                    delete r[k].schemaSnapshot;
                    delete r[k].schemaEndpoint;
                }
            const maskedForm = new Set(
                (r.formFields || []).filter(omitted).map((f) => f.id),
            );
            for (const group of [
                "headers",
                "parameters",
                "formFields",
                "pathParameters",
                "multipartParts",
            ])
                for (const f of r[group] || []) {
                    redact(f);
                    if (group === "multipartParts") {
                        if (maskedForm.has(f.id)) {
                            f.value = "";
                            f.enabled = false;
                        }
                        delete f.isMasked;
                    }
                    if (f.kind === "File") {
                        delete f.file;
                        f.value = "";
                        f.filename = "";
                    }
                }
            return r;
        }
        const environments = structuredClone(
            src.environments.filter((e) =>
                selected.has("environment/" + e.id.toUpperCase()),
            ),
        );
        for (const e of environments)
            for (const f of e.variables)
                if (masked.has(f.name) || omitted(f)) {
                    f.value = "";
                    f.isMasked = true;
                }
        const workspace = {
            version: 1,
            name: s.name,
            icon: src.icon,
            collections: groups,
            requests: src.requests.filter(wanted).map(clean),
            environments,
            history: [],
        };
        return {
            op: "export",
            workspace,
            drafts: s.drafts.filter(wanted).map(clean),
            authDefaults: settings(workspace, s.authDefaults),
            selected: [...selected],
            shape,
            editingData,
        };
    }
    function localBackup() {
        return {
            version: 1,
            name: s.name,
            document: s.document,
            drafts: s.drafts,
            tabs: s.tabs,
            active: s.active,
            closed: s.closed,
            authDefaults: settings(s.document, s.authDefaults),
        };
    }
    function verify(data) {
        if (!Array.isArray(data.drafts)) throw Error("Expected a draft list");
        check({
            ...data.workspace,
            requests: [...data.workspace.requests, ...data.drafts],
        });
    }
    // Restoring a backup into the original space must not collide with its
    // previous IDs, attach session files or inherit credentials from an open tab.
    function restoreLocal() {
        const data = JSON.parse(area.value);
        const doc = data.document,
            drafts = data.drafts;
        verify({ workspace: doc, drafts });
        const ids = new Map([["space", "space"]]),
            defaults = {};
        const fresh = (item) => {
            const next = uuid();
            ids.set(item.id, next);
            item.id = next;
        };
        for (const c of doc.collections) {
            const profile = publicAuth(c, data.authDefaults);
            fresh(c);
            delete c.authProfileID;
            if (profile) defaults[c.id] = { ...profile, id: c.id };
        }
        for (const e of doc.environments) fresh(e);
        for (const e of doc.environments)
            if (e.parentID) e.parentID = ids.get(e.parentID);
        if (doc.selectedEnvironmentID)
            doc.selectedEnvironmentID = ids.get(doc.selectedEnvironmentID);
        for (const r of [...doc.requests, ...drafts]) {
            fresh(r);
            delete r.authProfileID;
            delete r.tlsProfileID;
            delete r.foreignScripts;
            if (r.collectionID) r.collectionID = ids.get(r.collectionID);
            for (const k of [
                "multipartParts",
                "formFields",
                "headers",
                "parameters",
                "pathParameters",
            ])
                for (const f of r[k] || []) f.id = uuid();
        }
        doc.name = data.name || doc.name;
        const tabs = (entries) =>
            Array.isArray(entries)
                ? [...new Set(entries.map((id) => ids.get(id)).filter(Boolean))]
                : [];
        return {
            workspace: doc,
            drafts,
            authDefaults: defaults,
            tabs: tabs(data.tabs),
            closed: tabs(data.closed),
            active: ids.get(data.active),
            warnings: [
                "This local backup can contain private text and masked values. Sync links, active credentials and local file access are excluded. Restored items receive fresh identities.",
            ],
        };
    }
    function review(data) {
        verify(data);
        const { workspace: doc, drafts } = data;
        const local = format === "local",
            hasContent =
                doc.collections.length +
                    doc.requests.length +
                    doc.environments.length +
                    drafts.length >
                0;
        const adopt =
            local ||
            !hasContent ||
            !(
                list(s).length ||
                s.document.collections.length ||
                s.document.environments.length
            );
        let useName = adopt && !!doc.name,
            icon = adopt && !!doc.icon,
            color = adopt && !!doc.icon,
            newSpace = local,
            layout = local,
            restoreEnv = local,
            restoreAuth = true;
        const name = input(
            "New space name",
            doc.name || "Imported workspace",
            () => {},
        );
        function nameVisibility() {
            name.hidden = !newSpace || useName;
        }
        nameVisibility();
        const options = buttons();
        if (doc.name)
            options.append(
                tick("Name", useName, (v) => {
                    useName = v;
                    nameVisibility();
                }),
                p(doc.name),
            );
        if (doc.icon)
            options.append(
                tick("Icon", icon, (v) => (icon = v)),
                p(doc.icon.name),
                tick("Color", color, (v) => (color = v)),
                p(doc.icon.color),
            );
        if (local) {
            options.append(
                tick("Restore open and closed tabs", true, (v) => (layout = v)),
            );
            if (doc.selectedEnvironmentID)
                options.append(
                    tick(
                        "Restore environment selection",
                        true,
                        (v) => (restoreEnv = v),
                    ),
                );
            if (Object.keys(data.authDefaults).length)
                options.append(
                    tick(
                        "Restore public authentication settings",
                        true,
                        (v) => (restoreAuth = v),
                    ),
                );
        }
        const apply = button(
            "Apply reviewed data",
            async () => {
                if (prepared !== data || !dialog.open)
                    throw Error("Preview again");
                requireUnchanged();
                if (!hasContent && !icon && !color && !useName)
                    throw Error("Choose some content or space metadata");
                const destination = newSpace
                    ? space("Imported")
                    : structuredClone(s);
                const d = destination.document;
                if (useName || newSpace) {
                    const updated = (useName ? doc.name : name.value).trim();
                    if (
                        !updated ||
                        new TextEncoder().encode(updated).length > 256
                    )
                        throw Error(
                            "Use a nonempty space name up to 256 bytes",
                        );
                    destination.name = updated;
                }
                d.name = destination.name;
                if (doc.icon && (icon || color))
                    d.icon = {
                        name: icon ? doc.icon.name : d.icon?.name || "default",
                        color: color ? doc.icon.color : d.icon?.color || "gray",
                    };
                const hasDefault = d.environments.some((e) => e.isDefault);
                const added = structuredClone(doc.environments);
                if (hasDefault)
                    for (const e of added) {
                        e.isDefault = false;
                        e.followsWorkspaceDefault = false;
                    }
                d.environments.push(...added);
                d.collections.push(...doc.collections);
                d.requests.push(...doc.requests);
                if (restoreEnv && doc.selectedEnvironmentID)
                    d.selectedEnvironmentID = doc.selectedEnvironmentID;
                destination.drafts.push(...drafts);
                if (restoreAuth)
                    Object.assign(
                        destination.authDefaults,
                        settings(doc, data.authDefaults),
                    );
                const active =
                    (layout && data.active) ||
                    drafts[0]?.id ||
                    doc.requests[0]?.id ||
                    "space";
                const openTabs = layout ? data.tabs : drafts.map((r) => r.id);
                destination.tabs = [
                    ...new Set([...destination.tabs, ...openTabs, active]),
                ];
                if (layout)
                    destination.closed = [...destination.closed, ...data.closed]
                        .filter((id) => !destination.tabs.includes(id))
                        .slice(0, 25);
                destination.active = active;
                check({ ...d, requests: list(destination) });
                const old = library.data.active;
                requireUnchanged();
                apply.disabled = true;
                const index = newSpace ? library.data.spaces.length : old;
                library.data.spaces[index] = destination;
                library.data.active = index;
                try {
                    await save(false);
                } catch (error) {
                    library.data.active = old;
                    if (newSpace) library.data.spaces.pop();
                    else library.data.spaces[index] = here;
                    apply.disabled = false;
                    throw error;
                }
                if (newSpace) switchSpace(index);
                else {
                    Object.assign(here, destination);
                    library.data.spaces[index] = here;
                }
                dialog.close();
                render();
            },
            "primary",
        );
        choices.replaceChildren(
            p(
                doc.collections.length +
                    " collections · " +
                    doc.requests.length +
                    " saved · " +
                    drafts.length +
                    " drafts · " +
                    doc.environments.length +
                    " environments",
            ),
            p(data.warnings.join(" ")),
            tick("Import into new space", newSpace, (v) => {
                newSpace = v;
                nameVisibility();
            }),
            name,
            options,
            el(
                "pre",
                "",
                JSON.stringify(
                    { doc, drafts, authDefaults: data.authDefaults },
                    null,
                    2,
                ),
            ),
            apply,
        );
    }
    const preview = button(
        exporting ? "Prepare export" : "Preview",
        async () => {
            if (here !== s || client?.busy || pending)
                throw Error("Wait for the current request or sync to finish");
            invalidate();
            const token = revision;
            snapshot = current();
            preview.disabled = true;
            try {
                if (format === "local") {
                    if (exporting) {
                        if (
                            !confirm(
                                "This backup includes drafts, local environments and masked values in plain text. Continue?",
                            )
                        )
                            return;
                        area.value = JSON.stringify(localBackup(), null, 2);
                        generated = area.value;
                        return;
                    }
                    prepared = restoreLocal();
                } else {
                    if (exporting && !selected) {
                        choose({ choices: exportRows() });
                        return;
                    }
                    const result = await tools(
                        exporting
                            ? exportInput()
                            : {
                                  op: "import",
                                  text: area.value,
                                  format,
                                  selected: selected
                                      ? [...selected]
                                      : undefined,
                                  editingData,
                              },
                    );
                    if (!valid(token)) return;
                    requireUnchanged();
                    if (result.choices) {
                        choose(result);
                        return;
                    }
                    if (exporting) {
                        area.value = result.text;
                        generated = area.value;
                        return;
                    }
                    prepared = result;
                }
                review(prepared);
            } finally {
                preview.disabled = false;
            }
        },
        "primary",
    );
    function output() {
        if (!generated || area.value !== generated)
            throw Error("Prepare the export first");
        requireUnchanged();
        return generated;
    }
    client?.pause();
    dialog.addEventListener("close", () => reset(true), { once: true });
    show(
        exporting ? "Export" : "Import",
        menu,
        p(
            "Review URLs, headers and bodies for secrets. HTTPie conversions, commands and archive selection use this server's RillCore tools. Local backup stays in your browser.",
        ),
        exporting ? null : picker,
        area,
        buttons(
            preview,
            exporting ? button("Copy", () => copy(output())) : paste,
            exporting
                ? button("Download", () => download("Rill.json", output()))
                : null,
            button("Clear", () => reset(true)),
        ),
        choices,
    );
}

function cancelSyncOperation() {
    syncOperation?.abort();
    syncOperation = null;
}

// One operation owns a particular dialog, workspace and account. A close event
// may arrive after another dialog opened, and a response may outlive abort().
function syncButton(label, perform, cls = "") {
    const here = s,
        account = client;
    const control = button(
        label,
        async () => {
            const operation = new AbortController();
            const active = () =>
                !operation.signal.aborted &&
                dialog.open &&
                control.isConnected &&
                s === here &&
                client === account;
            if (syncOperation || !active()) return;
            syncOperation = operation;
            const controls = modal.querySelectorAll(
                "button:enabled, input:enabled",
            );
            for (const field of controls) field.disabled = true;
            $("problem").textContent = "";
            try {
                await perform(operation.signal, active);
            } catch (error) {
                if (active()) {
                    account?.requireReview(error);
                    report(error);
                }
            } finally {
                if (syncOperation === operation) syncOperation = null;
                for (const field of controls) field.disabled = false;
            }
        },
        cls,
    );
    return control;
}

function syncPanel() {
    const here = s;
    if (client) {
        client.pause();
        const current = client;
        function disconnect(message) {
            if (current !== client || here !== s) return;
            current.stop();
            client = null;
            delete here.sync;
            delete here.live;
            secrets.clear();
            dialog.close();
            $("status").textContent = message;
            refresh();
        }
        const result = el("div", "stack");
        const review = syncButton("Review changes", async (signal, active) => {
            if (current.busy) throw Error("Wait for the previous transfer");
            const remote = await current.read(signal);
            if (!active()) return;
            const doc = portable(here);
            const same = remote?.tag === s.sync?.tag;
            const actions = buttons();
            function guard() {
                if (
                    current !== client ||
                    JSON.stringify(doc) !== JSON.stringify(portable(s))
                )
                    throw Error("Local content changed. Review again.");
            }
            const allowLive = tick(
                "Keep saved edits in sync",
                !!s.live,
                (v) => {
                    s.live = v;
                    change();
                },
            );
            actions.append(
                syncButton(
                    "Publish saved items",
                    async (signal, active) => {
                        guard();
                        if (
                            remote &&
                            !confirm(
                                "Replace the server selection with these saved items? Remote-only data will be replaced.",
                            )
                        )
                            return;
                        if (remote)
                            s.recovery = {
                                document: remote.doc,
                                when: Date.now(),
                            };
                        await current.send(doc, remote?.tag, signal);
                        if (active()) dialog.close();
                    },
                    "primary",
                ),
            );
            if (remote)
                actions.append(
                    syncButton("Use server copy", async (signal, active) => {
                        guard();
                        if (
                            !confirm(
                                "Replace saved items and disconnect credentials? A recovery copy will be kept in this browser.",
                            )
                        )
                            return;
                        await current.confirm(remote.tag, signal);
                        if (!active()) return;
                        guard();
                        await current.receive(remote);
                        if (active()) dialog.close();
                    }),
                    syncButton("Keep both", async (_, active) => {
                        guard();
                        const other = space("Server copy · " + current.name);
                        other.document = remote.doc;
                        library.data.spaces.push(other);
                        await save(false);
                        if (!active()) return;
                        dialog.close();
                        switchSpace(library.data.spaces.indexOf(other));
                    }),
                );
            result.replaceChildren(
                p(
                    !remote
                        ? "New server space"
                        : same
                          ? "Server revision unchanged"
                          : "New server revision. Compare both copies.",
                ),
                heading("Local selection"),
                el("pre", "", JSON.stringify(doc, null, 2)),
                remote ? heading("Server selection") : "",
                remote
                    ? el("pre", "", JSON.stringify(remote.doc, null, 2))
                    : "",
                allowLive,
                actions,
            );
        });
        show(
            "Account · " + current.name,
            p(
                "Sync shares saved requests, collections and shareable environments. Drafts, local environments, attachments, private auth and masked values stay local. Inspect URLs, fields and bodies for secrets.",
            ),
            p($("status").textContent),
            buttons(
                review,
                button("Sign out", () =>
                    disconnect("Signed out. Local copy retained."),
                ),
                syncButton("Delete remote account", async (signal, active) => {
                    if (
                        !confirm(
                            "Delete ALL spaces in this account for every device?",
                        )
                    )
                        return;
                    await current.deleteAccount(signal);
                    if (active()) disconnect("Account deleted");
                }),
            ),
            result,
        );
        return;
    }
    signInPanel(here);
}

function signInPanel(here) {
    const key = input(
            "Invitation or account key",
            "",
            () => available.replaceChildren(),
            "password",
        ),
        name = input("Remote space", here.sync?.name || "default", () => {});
    const available = el("div", "stack");
    async function connect(signal, active, created = false) {
        const spaceName = name.value.trim();
        if (!/^[A-Za-z0-9_-]{1,64}$/.test(spaceName))
            throw Error("Use a valid space name");
        let token = key.value.trim();
        if (created) {
            token = await createAccount(token, signal);
            if (!active()) return;
        }
        const instance = new Sync(here, token, spaceName, (msg, refreshUI) => {
            if (client !== instance || s !== here) return;
            $("status").textContent = msg;
            if (refreshUI) render();
            save(false).catch(() => {});
        });
        instance.beforeReplace = clearPrivate;
        instance.isPrivate = () => secrets.size > 0 || files.size > 0;
        await instance.connect(signal);
        if (!active()) {
            instance.stop();
            return;
        }
        client = instance;
        instance.activate();
        if (created)
            show(
                "Save your account key",
                p(
                    "Save this once in a password manager. The key grants access to every remote space. It is held in memory only.",
                ),
                el("pre", "", token),
                buttons(
                    button("Copy", () => copy(token)),
                    button("I saved my key", syncPanel),
                ),
            );
        else syncPanel();
    }
    async function list(signal, active, after) {
        const { names, next } = await listSpaces(
            key.value.trim(),
            after,
            signal,
        );
        if (!active()) return;
        available.replaceChildren(
            ...names.map((n) => button(n, () => (name.value = n))),
        );
        if (next)
            available.append(
                syncButton("Next spaces", (signal, active) =>
                    list(signal, active, next),
                ),
            );
    }
    show(
        "Sync",
        p(
            "Optional, with your own server. Snapshots are encrypted before storage. The server receives the account key during sign-in and must be trusted.",
        ),
        label("Remote space", name),
        label("Invitation or account key", key),
        buttons(
            syncButton("Sign in", connect, "primary"),
            syncButton("List spaces", list),
            syncButton("Create with invitation", (signal, active) =>
                connect(signal, active, true),
            ),
        ),
        available,
    );
}
function addSpace() {
    named("New space", "Workspace", (name) => {
        library.data.spaces.push(space(name));
        switchSpace(library.data.spaces.length - 1);
    });
}
async function start() {
    if (!isSecureContext)
        throw Error(
            "Use HTTPS or a loopback origin for offline storage and sync.",
        );
    library = await openLibrary();
    appearance();
    s = library.data.spaces[library.data.active];
    $("editor").addEventListener("input", variableCompletion);
    document.addEventListener("pointerdown", (e) => {
        if (!e.target.closest("#suggestions")) $("suggestions")?.remove();
    });
    $("new").onclick = () => newRequest();
    $("addspace").onclick = addSpace;
    $("find").oninput = (e) => {
        filter = e.target.value.toLowerCase();
        displayLibrary();
    };
    $("sync").onclick = attempt(syncPanel);
    $("tools").onclick = settings;
    $("import").onclick = () => exchange(false);
    $("export").onclick = () => exchange(true);
    $("ai").onclick = () => suggest(null);
    $("close").onclick = () => {
        cancelSyncOperation();
        dialog.close();
    };
    dialog.oncancel = cancelSyncOperation;
    dialog.onclose = () => {
        if (dialog.open) return;
        cancelSyncOperation();
        modal.replaceChildren();
        client?.resume();
    };
    $("drawer").onclick = () =>
        document.querySelector("aside").classList.toggle("visible");
    $("notice").onclick = () => ($("notice").hidden = true);
    document.addEventListener(
        "keydown",
        attempt(async (e) => {
            if (dialog.open || !(e.metaKey || e.ctrlKey)) return;
            const key = e.key.toLowerCase();
            if (key === "enter" && selected()) {
                e.preventDefault();
                await send(selected());
            }
            if (key === "s" && selected()) {
                e.preventDefault();
                saveRequest(selected());
            }
            if (key === "i") {
                e.preventDefault();
                suggest(null);
            }
            if (key === "j") {
                e.preventDefault();
                newRequest();
            }
            if (key === "k") {
                e.preventDefault();
                document.querySelector("aside").classList.add("visible");
                $("find").focus();
            }
            if (key === "t" && e.shiftKey && s.closed.length) {
                e.preventDefault();
                open(s.closed[0]);
            }
            if (key === "f" && e.target.tagName === "TEXTAREA") {
                e.preventDefault();
                search(e.target);
            }
        }),
    );
    $("status").textContent = "Saved locally";
    render();
    if ("serviceWorker" in navigator)
        navigator.serviceWorker
            .register("/sw.js")
            .catch(() => report("Offline restart unavailable"));
}
start().catch(report);
