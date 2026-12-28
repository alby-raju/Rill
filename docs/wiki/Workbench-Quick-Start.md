# Your first request on a Mac

A request tells a server what to do. A response contains its answer. You can try both on your Mac without an API account, credentials or Terminal.

- **1.0.0 download** · [Create a local API](#create-a-local-api), then [ask for a reply](#ask-for-a-reply).
- **1.1.0 preview** · [Try the sample](#try-the-sample) to start the same exercise with one click.

## Try the sample

In the **1.1.0 preview**, choose the wave icon at the top left to go Home.

![The preview Home screen with Send sample request above the quick actions](https://raw.githubusercontent.com/alby-raju/Rill/main/docs/images/welcome-light.png)

1. Choose **Send sample request**. Rill saves a sample API and a request in this workspace. It starts the API on this Mac and sends `GET /health`.
2. Look at **Checks**. The reply is `200 OK`, just as the request expected. **View reply** opens the JSON body. Select **Checks** in the response to return.
3. Choose **Try 201** or change **Expected status** to `201`. Choose **Send**. The server still returns `200`, so Rill shows **Expected 201, received 200**.
4. Choose **Use 200** and **Send**. The check passes again.

Choose **Local Mocks** to see the calls or stop the sample. The server also stops when you quit or switch workspaces. The saved **Local health check** offers **Restart sample**. If you only change the expected status, Rill remembers it. After other edits, the Home action preserves your customized work and creates a new example as needed.

## Create a local API

Use these steps in **1.0.0** or to practice setting up your own routes.

1. Choose the grid below the Rill logo to open **Workspace tools → Sessions and testing → Local Mocks**.
2. Choose **New project**. Leave **Port** at `0` so Rill picks an available port.
3. Under **Routes**, choose **Add route**. Keep **GET**, replace the path with `/health` and set **Status** to `200`. In the **Response** body, enter `{"ok":true}`.
4. Choose **Start**. When you see **Listening**, choose **Copy URL**, then **Done**. The server keeps running.

## Ask for a reply

1. Choose **New request**. If a collection picker appears, choose **Unfiled**. Choose **Blank request**.
2. Leave the method at **GET**. Paste the copied address and append `/health`. Keep the `http://` prefix and the port number.
3. Choose **Send** (⌘Return). You should see **200** and `{"ok":true}`. Open **Headers** to inspect the response details. New responses start on **Body**, including when you return from another request and send again.
4. Under **Checks**, set **Expected status** to `200` and send again. Confirm the check passes. Rill saves your changes automatically in the local workspace.

| Try this | Expected result |
| --- | --- |
| Send `GET /health` with an expected status of `200` | The API replies `200` and the check passes. |
| Change **Expected status** to `201` and send again | The API still replies `200`. The check fails because the two numbers differ. |
| Restore `200` and send again | The check passes again. |

Try changing the path to `/missing` and sending again. A **404** means the server answered but no route matched. The check should fail. Restore `/health` and send again.

## Finish and reuse

Open **Local Mocks → Calls** to see what arrived, then choose **Stop**. To repeat the exercise later, start the saved project and copy its address again. Port `0` can yield a different number each time.

If the connection fails, check **Listening**, the port and the `http://` prefix. If **404** persists, compare the method and path, then **Restart** after editing routes.

## Next steps

- Choose **File → New Collection** to group related requests. See [running a collection](https://github.com/alby-raju/Rill/blob/main/docs/WORKBENCH-TOOLS.md#run-a-saved-collection).
- Open **Workspace tools → Request setup** for [environments, credentials and private certificates](https://github.com/alby-raju/Rill/blob/main/docs/DESKTOP-EXCHANGE.md).
- Open **Sessions and testing → Cookie Manager** under **Workspace tools** to inspect or clear sign-in cookies. They clear on quit. The CLI and collection runner have separate sessions.
- Try [more mock responses](https://github.com/alby-raju/Rill/wiki/Local-Mocks) or [run a collection in Terminal](https://github.com/alby-raju/Rill/wiki/CLI-Quick-Start).

[Step-by-step handbook](https://github.com/alby-raju/Rill/blob/main/docs/README.md) · [Get help or send feedback](https://github.com/alby-raju/Rill/wiki/Contributing-and-Support)
