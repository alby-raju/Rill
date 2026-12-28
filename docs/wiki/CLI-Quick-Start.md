# CLI quick start

Use Terminal on a Mac with Apple silicon and macOS 15 or later. You can try Rill without a real API or account. The [full walkthrough](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md) includes a local practice server, a sample collection and a fake token.

## Install once

Press **Command-Space**, type `Terminal` and press **Return**. Choose the setup for your download.

**Mac app** · Drag Rill to Applications, then run this command.

```sh
/Applications/Rill.app/Contents/Helpers/rill install
```

Download the standalone CLI ZIP from the [latest release](https://github.com/alby-raju/Rill/releases/latest). For 1.1.0, choose `RillCLI-1.1.0-arm64.zip`. Keep the extracted folder intact. Type `cd` followed by a space, drag the folder into Terminal and press **Return**. Install the command and run the local demo.

```sh
./bin/rill install
bash demo-cli.sh
```

The demo runs four requests, then deliberately retries an HTTP 401. Follow the installer's [PATH instructions](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#make-the-command-available-in-every-tab) so Terminal can find `rill`. Check your setup.

```sh
rill --version
rill doctor
rill help run
```

## Send a request

1. Preview this example. It works offline. Look for `"method" : "GET"` and `"sendsRequests" : false`.

   ```sh
   rill request GET https://example.test/health --offline
   ```

2. [Start the practice server](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#start-a-local-practice-server) in a separate tab. Follow the instructions to set `api` to the local address.
3. Send the request and check for HTTP **200**.

   ```sh
   rill request GET "$api/health"
   ```

Keep the practice server running for the [sample collection exercise](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#run-your-first-collection). Press **Control-C** in the server tab to stop it when finished.

## Run a collection file

For your own API, switch to the folder containing a Postman v2 collection. This example assumes `collection.json` uses a `{{token}}` variable and has a **Me** request inside **Accounts**.

1. Replace the example server address. Check the file and preview the destinations. These commands leave credentials unread.

   ```sh
   api=https://staging.example.test
   rill preflight ./collection.json --secret-env token=API_TOKEN
   rill run ./collection.json --server "$api" --secret-env token=API_TOKEN --dry-run --show-origins
   ```

2. Confirm every selected request can send its data to that server. Supply `API_TOKEN` through your secret store. Send just the **Me** request.

   ```sh
   rill run ./collection.json --server "$api" --secret-env token=API_TOKEN --request '/Accounts/Me'
   ```

3. When ready, run the whole file and save a report. Choose a fresh filename for each run.

   ```sh
   rill run ./collection.json --server "$api" --secret-env token=API_TOKEN --report ./results.json
   ```

For a Postman environment, use `--environment-file ./environment.json`. Set individual variables with `--env-var region=local`.

## Find saved collections and run one

List and search the **default** Mac workspace. A workspace switch in the app leaves the CLI default unchanged. To use a separate workspace file, add `--workspace ./workspace.json` to each command.

```sh
rill list
rill search Smoke
```

Replace `Smoke` with a saved collection name or ID. Check the configured servers and credentials first. The next command sends the requests. Add `--environment Local` to select a saved environment.

```sh
rill run-collection Smoke --detail
```

Use **Control-C** to cancel. Run `echo $?` immediately after a test run for its [exit code](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#terminal-run-experience).

[All commands](https://github.com/alby-raju/Rill/blob/main/docs/CLI-REFERENCE.md) · [Request options](https://github.com/alby-raju/Rill/blob/main/docs/CLI-REQUESTS.md) · [Collection options](https://github.com/alby-raju/Rill/blob/main/docs/CLI-COLLECTIONS.md) · [OAuth](https://github.com/alby-raju/Rill/blob/main/docs/CLI-OAUTH.md) · [TLS diagnostics](https://github.com/alby-raju/Rill/blob/main/docs/CLI-TLS-DIAGNOSTICS.md) · [Get help](https://github.com/alby-raju/Rill/wiki/Contributing-and-Support)
