# CLI quick start

The installed macOS app includes the CLI at `/Applications/Rill.app/Contents/Helpers/rill`. The [0.4.6 preview](https://github.com/alby-raju/Rill/releases/tag/v0.4.6-dev.1) also offers a standalone macOS CLI archive for Apple Silicon and Intel.

## Try a development build

In an extracted development CLI directory, run `bash demo-cli.sh` to watch a sample collection pass and a failed check retry. Use `bin/rill install` for a personal command, follow its PATH guidance, then run `rill doctor`. These features arrived after the published preview.

```sh
rill run collection.json --dry-run --show-origins --secret-env token=API_TOKEN
rill run collection.json --request '/Accounts/Me' --secret-env token=API_TOKEN
rill run collection.json --server https://staging.example.test --secret-env token=API_TOKEN
```

These examples assume the file references `{{token}}` and your shell supplies `API_TOKEN`. Review all selected destinations before overriding a server. See the [development CLI guide](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#run-your-first-collection) for OAuth renewal, private CAs and live progress controls.

## Enable the preview command in every zsh terminal

Run once:

```sh
grep -qxF "alias rill='/Applications/Rill.app/Contents/Helpers/rill'" ~/.zshrc ||
  echo "alias rill='/Applications/Rill.app/Contents/Helpers/rill'" >> ~/.zshrc
source ~/.zshrc
rill --version
rill --help
```

This alias is for interactive zsh sessions. In scripts and CI, use the explicit executable path or install a CLI binary on PATH from the standalone macOS ZIP. Adjust the app path if installed elsewhere.

## Find saved collections and run one

```sh
rill list
rill search "Smoke"
rill run-collection "Smoke" --detail
```

Replace `Smoke` with a real collection name or ID. These commands send actual requests to the configured endpoints. By default the CLI uses the desktop workspace. For automation, export and use a separate native workspace file:

```sh
rill run-collection "Smoke" \
  --workspace ./workspace.json \
  --environment "Local" \
  --detail \
  --report ./results.json --report-format json
```

The environment is a saved name/ID, not an environment-file path. Report files are exclusive unless `--overwrite` is supplied. Ctrl+C cancels a run. Exit statuses include 0 success, 2 configuration/input, 3 runtime, 4 checks failed and 130 cancellation.

## Run a collection file

Run offline preflight first, then send requests if the file is supported.

```sh
rill preflight ./collection.json --environment-file ./environment.json --json
rill run ./collection.json --environment-file ./environment.json \
  --env-var region=local --report ./file-results.json --report-format json
```

Postman v2 file runs support exact nested folder selection, explicit globals, JSON/CSV iteration data, and file-based TLS. For a native workspace file, use `rill run ./workspace.json --format native --collection "Smoke"`. Native runs support saved Rill workflow checks; the Postman file path checks for HTTP 2xx and blocks foreign scripts before sending traffic. Use the [CLI reference](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md) for syntax, precedence, TLS scope, and unsupported inputs.

## Inspect and stream a request

```sh
rill request :8080/health --offline
rill request :8080/events --stream
```

The offline example prepares the request without sending it. The streaming example sends a request to your local server. The [CLI reference](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#ad-hoc-http-requests-development-source) also covers proxy CA trust, redirect tracing, resumable downloads, and encrypted HTTPS sessions.
