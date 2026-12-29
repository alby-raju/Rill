import assert from "node:assert/strict";

export const workbenchSchema = {
    data: {
        __schema: {
            queryType: { name: "Root" },
            types: [
                {
                    kind: "OBJECT",
                    name: "Root",
                    fields: [
                        {
                            name: "health",
                            type: { kind: "SCALAR", name: "String" },
                        },
                    ],
                },
            ],
        },
    },
};

// A separate browser context prevents the sync test or an old connection
// from supplying consent, credentials, a cached schema or a saved prompt.
export async function verifyWorkbench(page, origin) {
    const click = (name) =>
        page.getByRole("button", { name, exact: true }).first().click();
    const input = (name) => page.getByLabel(name, { exact: true }).first();
    const dialog = page.locator("dialog");
    const close = () =>
        dialog.getByRole("button", { name: "Close", exact: true }).click();
    const address = input("URL or description");
    const schemaCalls = [];
    page.on("request", (request) => {
        if (
            request.url().startsWith(origin + "/workbench-gql") &&
            request.method() !== "OPTIONS"
        ) {
            schemaCalls.push({
                url: request.url(),
                method: request.method(),
                body: request.postDataJSON(),
            });
        }
    });
    await click("New request");
    const initial = origin + "/workbench-gql";
    await address.fill(initial);
    await click("Save");
    await dialog.getByRole("button", { name: "Save", exact: true }).click();
    await address.fill("? Describe a private test");
    await address.press("Enter");
    assert.equal(
        await input("Describe an API request").inputValue(),
        "Describe a private test",
    );
    await close();
    await page.reload();
    assert.equal(await address.inputValue(), initial);
    await address.fill("curl '" + origin + "/synthetic'");
    await address.press("Enter");
    assert.match(
        await input("File or clipboard content").inputValue(),
        /^curl /,
    );
    await close();
    await page.reload();
    assert.equal(await address.inputValue(), initial);
    await input("Body type").selectOption("GraphQL");
    await input("GraphQL query").fill("{ health }");
    assert.equal(schemaCalls.length, 0);
    const auto = input(
        "Fetch automatically after connection changes in this tab",
    );
    await auto.check();
    const loaded = page.getByText("Schema loaded", { exact: true });
    await loaded.waitFor();
    assert.equal(schemaCalls.length, 1);
    assert.equal(schemaCalls[0].method, "POST");
    assert.match(schemaCalls[0].body.query, /__schema/);
    assert(!schemaCalls[0].body.query.includes("health"));
    await click("Validate");
    await page.getByText("Valid against schema", { exact: true }).waitFor();
    await address.fill(initial + "2");
    await loaded.waitFor();
    assert.equal(schemaCalls.length, 2);
    assert.equal(schemaCalls[1].url, initial + "2");
    await auto.uncheck();
    await address.fill(initial + "3");
    const rebind = "Use saved schema with current settings";
    await page.getByRole("button", { name: rebind, exact: true }).waitFor();
    await click(rebind);
    await loaded.waitFor();
    await page.reload();
    await page.getByRole("button", { name: rebind, exact: true }).waitFor();
    assert.equal(await auto.isChecked(), false);
    assert.equal(schemaCalls.length, 2);
    await click("Auth");
    await input("Authentication").selectOption("Bearer token");
    await input("Credential").fill("PRIVATE_BROWSER_FIXTURE");
    await click("Preview");
    const safe = page.locator("#editor .pane").first().locator("pre");
    assert(!(await safe.textContent()).includes("PRIVATE_BROWSER_FIXTURE"));
    await click("Complete request…");
    await dialog.getByText("Complete local request", { exact: true }).waitFor();
    await input("Complete preview format").selectOption("Headers");
    assert(
        (await dialog.locator("pre").textContent()).includes(
            "PRIVATE_BROWSER_FIXTURE",
        ),
    );
    await close();
    await click("Body");
    await input("Body type").selectOption("Raw text");
    await page
        .getByRole("textbox", { name: "Body", exact: true })
        .fill('{"next":"/other"}');
    await click("Links");
    assert.equal(
        await dialog
            .getByRole("button", { name: origin + "/other", exact: true })
            .count(),
        1,
    );
    await close();
    console.log(
        "PASS prompt and command cancellation, GraphQL consent, connection change, rebind, offline recovery, private snapshots and links",
    );
}
