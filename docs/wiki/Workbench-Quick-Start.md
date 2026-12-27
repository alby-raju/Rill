# Your first request on a Mac

A request tells a server what to do. A response contains its answer. You'll create a mock server on this Mac so you can try both sides without a real API, credentials or Terminal.

## Create a local API

1. Choose the grid below the Rill logo to open **Workspace tools → Sessions and testing → Local Mocks**.
2. Choose **New project**. Leave **Port** at `0` so Rill picks an available port.
3. Under **Routes**, choose **Add route**. Keep **GET**, replace the path with `/health` and set **Status** to `200`. In the **Response** body, enter `{"ok":true}`.
4. Choose **Start**. When you see **Listening**, choose **Copy URL**, then **Done**. The server keeps running.

## Ask for a reply

1. Choose **New request**. If a collection picker appears, choose **Unfiled**. Choose **Blank request**.
2. Leave the method at **GET**. Paste the copied address and append `/health`. Keep the `http://` prefix and the port number.
3. Choose **Send** (⌘Return). You should see **200** and `{"ok":true}`. Open **Headers** to inspect the response details. New responses start on **Body**, including when you return from another request and send again.
4. In **Checks**, set the expected status to `200` and send again. Confirm the check passes. Rill saves your changes automatically in the local workspace.

Try changing the path to `/missing` and sending again. A **404** means the server answered but no route matched. The check should fail. Restore `/health` and send again.

## Finish and reuse

Open **Local Mocks → Calls** to see what arrived, then choose **Stop**. To repeat the exercise later, start the saved project and copy its address again. Port `0` can yield a different number each time.

If the connection fails, check **Listening**, the port and the `http://` prefix. If **404** persists, compare the method and path, then **Restart** after editing routes.

## Next steps

- Create a **File → New Collection** to group related requests. See [running a collection](https://github.com/alby-raju/Rill/blob/main/docs/WORKBENCH-TOOLS.md#run-a-saved-collection).
- Open **Workspace tools → Request setup** for [environments, credentials and private certificates](https://github.com/alby-raju/Rill/blob/main/docs/DESKTOP-EXCHANGE.md).
- Open **Sessions and testing → Cookie Manager** under **Workspace tools** to inspect or clear sign-in cookies. They clear on quit. The CLI and collection runner have separate sessions.
- Try [more mock responses](https://github.com/alby-raju/Rill/wiki/Local-Mocks) or [run a collection in Terminal](https://github.com/alby-raju/Rill/wiki/CLI-Quick-Start).
