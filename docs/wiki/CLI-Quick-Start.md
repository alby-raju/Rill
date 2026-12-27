# CLI quick start

Use Terminal on a Mac with Apple silicon running macOS 15 or later to send requests and run collections. The [Mac walkthrough](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md) includes a practice server, sample JSON and a fake token. You can complete it without a real API or user account.

## Install once

Open Terminal with Command-Space. If you installed Rill in Applications, run the command below.

```sh
/Applications/Rill.app/Contents/Helpers/rill install
```

If you downloaded the [standalone CLI ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-arm64.zip), keep the extracted folder intact. Type `cd` followed by a space, drag the folder into Terminal, press Return and run the next block instead.

```sh
./bin/rill install
bash demo-cli.sh
```

The demo runs four requests and deliberately retries one HTTP 401. Follow the printed PATH guidance to use `rill` in new tabs. See [zsh setup](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#make-the-command-available-in-every-tab) to save the setting.

```sh
rill --version
rill doctor
rill help run
```

## Send a request

Substitute your API address. The first command prepares a request offline. The second sends it. A normal summary omits the body. Use `--stream` to print raw bytes only in a private terminal.

```sh
rill request https://api.example.test/health --offline
rill request https://api.example.test/health
```

## Run a collection file

Change to the folder containing a Postman v2 collection. The following example assumes a `{{token}}` variable, an **Accounts** folder and a **Me** request. Replace the server address. Review all selected destinations before sending credentials.

```sh
api=https://staging.example.test
rill preflight ./collection.json --secret-env token=API_TOKEN
rill run ./collection.json --server "$api" --secret-env token=API_TOKEN --dry-run --show-origins
```

The preview leaves credentials unread. For the live commands, supply `API_TOKEN` through your secret store. The first sends one request. The second runs the whole collection and saves a new report.

```sh
rill run ./collection.json --server "$api" --secret-env token=API_TOKEN --request '/Accounts/Me'
rill run ./collection.json --server "$api" --secret-env token=API_TOKEN --report ./results.json
```

For a Postman environment, use `--environment-file ./environment.json`. Set individual values with `--env-var region=local`. For an exported Rill workspace, use `rill run ./workspace.json --format native --collection Smoke`.

## Find saved collections and run one

```sh
rill list
rill search Smoke
rill run-collection Smoke --detail
```

Replace `Smoke` with a saved name or ID. The last command sends requests to the configured endpoints. Add `--workspace ./workspace.json` to use a separate workspace and `--environment Local` to choose a saved environment by name or ID.

Use Control-C to cancel. Exit codes for test runs are 0 for success, 2 for configuration errors, 3 for runtime errors, 4 for failed checks and 130 for cancellation.

See [all commands](https://github.com/alby-raju/Rill/blob/main/docs/CLI-REFERENCE.md), [request options](https://github.com/alby-raju/Rill/blob/main/docs/CLI-REQUESTS.md), [collection options](https://github.com/alby-raju/Rill/blob/main/docs/CLI-COLLECTIONS.md), [OAuth](https://github.com/alby-raju/Rill/blob/main/docs/CLI-OAUTH.md) and [TLS diagnostics](https://github.com/alby-raju/Rill/blob/main/docs/CLI-TLS-DIAGNOSTICS.md).
