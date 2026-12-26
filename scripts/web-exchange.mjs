import assert from "node:assert/strict";

// Use a fresh browser profile. All credentials and uploads below are synthetic.
export async function verifyExchange(page, origin) {
    const dialog = page.locator("dialog");
    const action = (name) =>
        dialog.getByRole("button", { name, exact: true }).click();
    const field = (name) => dialog.getByLabel(name, { exact: true });
    const area = field("File or clipboard content");
    const format = field("Format");
    const waitForOutput = async () => {
        await page.waitForFunction(() =>
            document.querySelector("dialog textarea")?.value.startsWith("{"),
        );
        return JSON.parse(await area.inputValue());
    };
    const close = async () => {
        await action("Close");
        await dialog.waitFor({ state: "hidden" });
    };
    const backup = async () => {
        await page.locator("#export").click();
        await format.selectOption("local");
        await action("Prepare export");
        const value = await waitForOutput();
        await close();
        return value;
    };
    const base = {
        method: "GET",
        url: origin + "/web-import",
        headers: [],
        queryParams: [],
        pathParams: [],
        body: { type: "none" },
    };
    const draft = {
        ...base,
        name: "Review draft",
        auth: {
            type: "bearer",
            credentials: { username: "", password: "WEB_PRIVATE_TOKEN" },
        },
    };
    const group = {
        name: "Examples",
        auth: {
            type: "basic",
            credentials: { username: "reader", password: "WEB_PRIVATE_AUTH" },
        },
        requests: [
            { ...base, name: "Saved example", auth: { type: "inherited" } },
        ],
    };
    const env = {
        name: "Local settings",
        isLocalOnly: true,
        isDefault: false,
        variables: [
            { name: "secret", value: "WEB_PRIVATE_VAR", isSecret: true },
        ],
    };
    const source = {
        meta: { version: "1.0.0", format: "httpie", contentType: "workspace" },
        entry: {
            name: "Imported library",
            icon: { name: "rocket", color: "orange" },
            collections: [group],
            environments: [env],
            drafts: [draft],
        },
    };
    await page.locator("#import").click();
    await field("Select file").setInputFiles({
        name: "workspace.httpie.json",
        mimeType: "application/json",
        buffer: Buffer.from(JSON.stringify(source)),
    });
    await page.waitForFunction(() =>
        document
            .querySelector("dialog textarea")
            ?.value.includes("Imported library"),
    );
    await action("Preview");
    await field("Drafts · Review draft").waitFor();
    await action("Clear");
    assert.equal(await area.inputValue(), "");
    assert.equal(await field("Drafts · Review draft").count(), 0);
    await area.fill(JSON.stringify(source));
    await action("Preview");
    await field("Drafts · Review draft").waitFor();
    await action("Preview");
    await field("Color").uncheck();
    assert(
        !(await dialog.locator("pre").textContent()).includes("WEB_PRIVATE"),
    );
    await action("Apply reviewed data");
    await dialog.waitFor({ state: "hidden" });
    assert.equal(
        await page
            .locator("#editor")
            .getByLabel("Request name", { exact: true })
            .inputValue(),
        "Review draft",
    );
    const first = await backup();
    assert.equal(first.name, source.entry.name);
    assert.deepEqual(first.document.icon, { name: "rocket", color: "gray" });
    assert.equal(first.document.requests.length, 1);
    assert.equal(first.drafts.length, 1);
    assert.equal(
        first.authDefaults[first.document.collections[0].id].username,
        "reader",
    );
    assert(!JSON.stringify(first).includes("WEB_PRIVATE"));
    assert(!("sync" in first));
    const sent = [];
    const observe = (request) => {
        if (request.url().endsWith("/v1/tools"))
            sent.push(request.postDataJSON());
    };
    page.on("request", observe);
    await page.locator("#export").click();
    await action("Prepare export");
    assert.equal(await field("Drafts · Review draft").count(), 0);
    await action("Prepare export");
    const published = await waitForOutput();
    assert.equal(published.entry.collections.length, 1);
    assert.equal(
        published.entry.drafts.length + published.entry.environments.length,
        0,
    );
    assert(sent.length === 1 && !JSON.stringify(sent).includes("Review draft"));
    await field("Show private items").check();
    assert.equal(await area.inputValue(), "");
    await action("Clear visible");
    await field("Drafts · Review draft").check();
    await field("Include Rill editing data for round trips").check();
    await action("Prepare export");
    const onlyDraft = await waitForOutput();
    assert.equal(onlyDraft.entry.drafts[0].name, "Review draft");
    assert(!onlyDraft.entry.collections.length && !!onlyDraft.rillEditing);
    await field("Show private items").uncheck();
    assert.equal(await area.inputValue(), "");
    await close();
    page.off("request", observe);

    // A local restore must never reuse session IDs, even in a new local space.
    await page.locator("#import").click();
    await format.selectOption("local");
    await area.fill(JSON.stringify(first));
    await action("Preview");
    assert(await field("Import into new space").isChecked());
    await field("Name").uncheck();
    await field("New space name").fill("Restored items");
    await action("Apply reviewed data");
    await dialog.waitFor({ state: "hidden" });
    const restored = await backup();
    assert.equal(restored.name, "Restored items");
    assert.notEqual(restored.drafts[0].id, first.drafts[0].id);
    assert.equal(restored.active, restored.drafts[0].id);
    assert(restored.tabs.includes(restored.active));
    assert.equal(
        restored.document.requests[0].collectionID,
        restored.document.collections[0].id,
    );
    assert.equal(
        restored.authDefaults[restored.document.collections[0].id].username,
        "reader",
    );

    // Simulate an edit that lands after conversion and before the reviewed write.
    await page.locator("#import").click();
    await format.selectOption("command");
    await area.fill("curl '" + origin + "/stale'");
    await action("Preview");
    await dialog.getByRole("button", { name: "Apply reviewed data" }).waitFor();
    await page
        .locator("#editor")
        .getByLabel("Request name", { exact: true })
        .evaluate((node) => {
            node.value = "Newer edit";
            node.dispatchEvent(new Event("input"));
        });
    await action("Apply reviewed data");
    await page
        .locator("#problem")
        .getByText("Review again", { exact: false })
        .waitFor();
    await format.selectOption("httpie");
    assert.equal(await area.inputValue(), "");
    await close();
    const after = await backup();
    assert.equal(after.drafts.length, 1);
    assert.equal(after.drafts[0].name, "Newer edit");
    // An independent library handle wins a real IndexedDB write between Preview and Apply.
    await page.locator("#import").click();
    await format.selectOption("command");
    await area.fill("curl '" + origin + "/conflict'");
    await action("Preview");
    await dialog.getByRole("button", { name: "Apply reviewed data" }).waitFor();
    await page.evaluate(async () => {
        const { openLibrary } = await import("/model.js");
        const library = await openLibrary();
        library.data.spaces[library.data.active].name = "Peer change";
        await library.save();
    });
    await action("Apply reviewed data");
    await page
        .locator("#problem")
        .getByText("different tab", { exact: false })
        .waitFor();
    await close();
    assert.equal((await backup()).drafts.length, 1);
    await page.reload();
    await page
        .locator("#editor")
        .getByLabel("Request name", { exact: true })
        .waitFor();
    const winner = await backup();
    assert.equal(winner.name, "Peer change");
    assert.equal(winner.drafts.length, 1);
    console.log(
        "PASS web file and command import, metadata, private selection, local backup and stale review",
    );
}
