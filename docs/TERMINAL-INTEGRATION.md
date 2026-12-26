# HTTPie runtimes and Rill update checks

## Choosing a sender

Use `rill http` or `rill https` for Rill’s terminal sender and `rill request` for its masked-summary workflow. Run `rill http --manual` for terminal options. `rill httpie cli export-args` lists the native terminal parser’s options.

Use the explicit runtime command when you need HTTPie itself, including its executable plugins, session upgrade tools or an option combination the native sender cannot reproduce. You supply an existing, trusted installation. Rill never discovers it from `PATH`, loads plugins into the workbench, or automatically switches senders.

```sh
runtime=/absolute/path/to/trusted/venv/bin
export HTTPIE_CONFIG_DIR="$HOME/.config/httpie-isolated"
rill httpie --runtime-dir "$runtime" http --version
rill httpie --runtime-dir "$runtime" http --offline --ignore-netrc --ignore-stdin https://example.test name=Rill
rill httpie --runtime-dir "$runtime" https --help
rill httpie --runtime-dir "$runtime" httpie plugins list
```

The command after the directory must be `http`, `https` or `httpie`. Pass HTTPie arguments after that command. For example, HTTPie’s [plugin manager](https://httpie.io/docs/cli/plugin-manager) handles `httpie plugins install PACKAGE`, `httpie plugins upgrade PACKAGE` and `httpie plugins uninstall PACKAGE` in the selected profile. Review the package and its dependencies before running install or upgrade commands. An installed authentication, transport, converter or formatter plugin runs within the external HTTPie process. Native `rill http`, `rill https`, `rill request`, workspaces and file runs continue to use Rill’s own capabilities and limits.

### Trust and privacy

Choosing `--runtime-dir` gives the selected executable, its interpreter, configuration and plugins the same privileges as running them directly. **Only select software and profiles you trust.** Path checks do not authenticate package contents, check interpreter dependencies, or sandbox a plugin.

- Use an absolute physical directory with no symlink components, `.`, `..` or colons. Each directory and the selected regular executable must be owned by your account or root. Group and world writes are rejected, except on root-owned sticky parent directories such as `/private/tmp`. Set-user-ID and set-group-ID executables are rejected.
- No shell interprets the forwarded argument list. HTTPie takes over the process, standard streams, terminal, signals and exit status. Its raw output and errors can include secrets. Rill’s redaction, request limits, Keychain integration and redirect restrictions do not govern this process.
- The runtime inherits the calling environment, including proxy settings, tokens, home directory and `HTTPIE_CONFIG_DIR`. Use an isolated environment when appropriate. Rill removes `PYTHON*`, `DYLD_*` and `VIRTUAL_ENV` overrides, disables the Python user site and bytecode writes, sets `PYTHONSAFEPATH`, and sets `PATH` to the selected directory and standard system directories. Install plugins in the intended HTTPie profile or virtual environment.
- Without `HTTPIE_CONFIG_DIR`, HTTPie chooses its normal profile. HTTPie sessions can contain plaintext authentication, headers and cookies. Avoid pointing HTTPie at Rill’s encrypted session files. Rill does not convert encrypted sessions into HTTPie JSON.

### Upgrading HTTPie sessions

Back up the profile first. These commands modify the selected HTTPie JSON files in place. The first targets one named session. The second covers all named sessions in the profile. `--bind-cookies` binds older domainless cookies to the session’s host.

```sh
rill httpie --runtime-dir "$runtime" httpie cli sessions upgrade --bind-cookies example.test demo
rill httpie --runtime-dir "$runtime" httpie cli sessions upgrade-all --bind-cookies
```

The selected HTTPie version determines supported [session layouts](https://httpie.io/docs/cli/sessions) and migration behavior. Rill’s own encrypted sessions keep their origin and key requirements.

## Importing and editing encrypted Rill sessions

Use `rill httpie cli sessions` for offline, native edits. No HTTPie runtime or server is involved. Supply an exact HTTPS origin with an optional port and no credentials, query, fragment or resource path. Every command accepts a terminal session name or explicit path and an optional `--session-key-file FILE`. Use the same key selection when sending. Named sessions and the default key live under `$RILL_HTTP_CONFIG_DIR/sessions` or `~/.config/rill/http/sessions`. An explicit key file must already contain 64 hexadecimal digits.

```sh
origin=https://api.example.test
rill httpie cli sessions import --origin "$origin" --session demo --file ./private-session.json
rill httpie cli sessions inspect --origin "$origin" --session demo
rill httpie cli sessions set-header --origin "$origin" --session demo --name X-Project --file ./private-value.txt
rill httpie cli sessions set-cookie --origin "$origin" --session demo --name preference --path /v1 --file ./private-cookie.txt
rill httpie cli sessions remove-cookie --origin "$origin" --session demo --name preference --path /v1
rill httpie cli sessions remove-header --origin "$origin" --session demo --name X-Project
```

- **Import** creates a fresh encrypted session from HTTPie 3.2.4 JSON up to 256 KiB. The plaintext source remains unchanged. Upgrade older JSON separately using the HTTPie commands above. The source and private value files must be regular, owned by your account, mode `0600`, with no symlinks or hard links.
- The importer accepts an empty authentication record, Basic or Digest credentials with printable ASCII username and password, or a Bearer token. Raw Basic and Digest pairs require an unambiguous `user:password` without backslash escapes. A direct Authorization field is allowed only in the absence of another authentication method.
- Accept and User-Agent override sender defaults. Repeated ordinary fields keep their value order. Duplicate credentials, repeated singleton headers, duplicate JSON keys, unknown fields, plugin authentication and transport-managed fields fail the import. The native limit is 32 saved field values including authorization.
- Terminal sessions carrying Digest credentials or repeated headers use a versioned encrypted record. Older readers and the masked `request` workflow reject these records. A Digest password is available only to the terminal sender for a verified connection to the bound HTTPS origin. Offline previews have no server challenge and cannot compute a Digest response.
- Cookies without a domain bind to the specified host. Other cookies must match that host or a leading-dot parent domain. Imported cookies stay restricted to the exact origin, preserving their path, secure flag and future expiry. Expired records, mismatched hosts, malformed values and duplicate name/path pairs fail the import. The maximum is 128 cookies.
- **Set** creates or replaces one entry and can start a new session. Supply a UTF-8 file containing a single value. One final LF or CRLF is removed. Header names are case-insensitive. Setting or removing a repeated header replaces or removes the whole group. Cookie names and paths are exact, with `/` as the default path. A manually set cookie is secure and host-bound with no expiry date. **Remove** requires an existing entry. Use `remove-header --name Authorization` with the origin and session to clear stored authentication.
- Successful commands print JSON containing header and cookie names with masked values. Inspection leaves ciphertext unchanged. The sender and editor share the exclusive lock, origin check and atomic save. File, origin and lock errors do not replace a prior session. Keep the source and key private.

### Preview without sending

```sh
rill https --offline --session-read-only demo api.example.test/v1
```

A preview may print saved cookies, headers and Basic or Bearer credentials. Use `inspect` for masked output. Neither preview mode creates a key, session or lock file. Either flag starts with an empty preview when the file is missing. A live `--session-read-only` request creates a missing session once and leaves existing sessions unchanged. A copied session without a lock sidecar uses a read lock on the encrypted file itself.

## Checking for a Rill release

```sh
rill httpie cli check-updates
```

This explicitly requests public release metadata from GitHub’s API for [alby-raju/Rill](https://github.com/alby-raju/Rill/releases). It compares the build’s development tag against recognized stable and development tags in the latest 30 entries. It prints the selected tag and link, or reports when no matching release is available. Network or response validation failures return a nonzero status. The check never installs an update, downloads an artifact or opens a browser. It uses the same release reader as the desktop, without workspace cookies or credentials.

To use HTTPie’s own update checker, explicitly select the runtime and invoke `httpie cli check-updates` after the directory.

## Local verification

Use the existing HTTPie 3.2.4 virtual environment you want to verify. The following check creates a temporary profile with an in-memory transport, authentication, binary converter and formatter. It exercises plugin discovery, all four hooks, both session upgrade commands on synthetic 3.0.0 files and encrypted import of the upgraded Basic result. It also creates a real Digest record through the runtime, imports it, and checks that a native preview preserves the encrypted bytes. It builds two small test wheels locally. With package indexes and dependencies disabled, HTTPie installs, lists, upgrades and removes the synthetic plugin in the temporary profile. No public registry or external test service is needed.

```sh
swift build --product RillCLI
python3 scripts/verify-httpie-runtime.py --rill "$(swift build --show-bin-path)/RillCLI" --runtime-dir "$runtime"
```

The fixture-backed Swift suite also checks unsafe directory rejection, argument and binary-stream forwarding, process status and signal handling. These exercises cover the chosen runtime boundary. They do not establish native plugin support or verify every third-party plugin.
