# HTTP requests from Terminal

[Start here](CLI.md) · [Collections](CLI-COLLECTIONS.md) · [Command reference](CLI-REFERENCE.md)

| Task | Read this section |
|---|---|
| Send a request with a redacted summary, use a saved profile or download a file | [Ad-hoc HTTP requests](#ad-hoc-http-requests) |
| Save an encrypted cookie jar | [Persist cookies](CLI-REQUESTS.md#persist-cookies-across-requests) |
| Use HTTPie-style fields and raw output | [Terminal commands](#httpie-style-terminal-commands) |
| Configure a proxy or client identity for `http` and `https` | [Transport, authentication and sessions](#transport-authentication-and-sessions) |
| Control terminal output and exit status | [Output and automation](CLI-REQUESTS.md#output-and-automation) |

For a private issuer or client identity with `request`, see [file TLS options](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files). For automatic bearer tokens, see [OAuth](CLI-OAUTH.md).

## Ad-hoc HTTP requests

```sh
rill request :8080/health --save-test ./health.json
rill run ./health.json --format native
```

The first command sends a request and creates a new plaintext native file with the received status as the expectation. Check that status before keeping it. Use self-contained inline requests. File bodies, sessions, authentication options, environment dependencies and credential-like field names are rejected. Raw bodies and ordinary fields may still contain private data.

```sh
rill request GET https://example.test/health --json
rill request :8080/health --json
rill request POST 'https://example.test/items' -H 'Content-Type: application/json' \
  -d '{"name":"{{name}}"}' --env-var name=fixture --output ./response.json
rill request GET '{{base}}/health' --workspace ./workspace.json \
  --environment Local --auth-profile Service --tls Corporate
```

`request [METHOD] URL` uses the shared HTTP engine without creating a request or reading the desktop workspace. It accepts the standard methods and custom HTTP tokens up to 64 ASCII bytes. Explicit methods are uppercased. Omit the method for GET, or POST when a body option is supplied, including an empty body. `:`, `:/health` and `:8080/health` expand to HTTP URLs on `localhost`. For a bare host, supply `--default-scheme https` or `--default-scheme http`, for example `rill request example.test/health --default-scheme https`. The option also selects the scheme for localhost shorthand and preserves explicitly written schemes. Scheme completion runs before variable expansion. If a variable supplies the entire URL, omit the option and include its scheme in the variable. Saved environments/authentication/TLS profiles require an explicit `--workspace`. Only metadata is loaded, with named credentials resolved by the existing credential provider when needed. Nothing is saved back.

Add `--offline` to preview preparation for a buffered request without sending it. The JSON summary shows the method, body size when known, and whether named credentials defer validation. Add `--raw-preview` to include the prepared URL, headers and base64 body. Raw preview can expose inline secrets and rejects requests that need named credentials. It represents the prepared request before transport adds its own headers. Offline mode supports inline, text-file and URL-encoded form bodies. Streaming uploads, sessions, explicit TLS options and response destinations require a live request.

Repeat `--query-param NAME=VALUE` to append query fields to a live request or offline preview. Split each field at the first equals sign. Empty values and repeated names are allowed. The engine expands variables and percent-encodes the new fields while preserving the existing URL query.

Repeat `--header-file NAME=FILE` to read individual header values from local files in live requests and offline previews. Each file must be a regular UTF-8 file of at most 8 KiB. Trailing CR and LF bytes are stripped. Embedded line breaks and template markers (`{{`) are rejected. Response destinations and cookie session paths must be distinct from these inputs. If you use `--raw-preview`, the preview includes the file-backed header values.

Repeat `--json-field PATH=TEXT` or `--json-field PATH:=JSON` to compose a JSON object. For example, use `--json-field 'user[name]=Ada'` and `--json-field 'user[active]:=true'`. In array paths, `[]` appends and `[0]` addresses an index. Indices start at zero and can leave null gaps. Top-level array paths and escaped object keys are supported. Quote bracket paths for your shell. Duplicate assignments and conflicting paths fail before sending. Values are literal, and typed values keep their JSON types. Use this option as the sole body source for a request, including offline previews.

Use `--body-stdout` to pipe the raw response body into another command. Stdout contains only the buffered body bytes, including for HTTP error responses. Diagnostics stay on stderr, and the HTTP exit status is unchanged. This explicit raw output can contain sensitive data. Choose it as the sole response output mode.

Use `--stream` to send raw response chunks to stdout as transport receives them. This mode does not buffer the full body and is exclusive with formatted output, headers-only output, file destinations, `--quiet`, and `--json`. Bytes already delivered to a pipe remain there if the request later fails or is canceled. Diagnostics and redirect traces use stderr. The normal HTTP failure status and cancellation exit codes apply.

Use `--pretty-json` to print only the UTF-8 JSON response body with two-space indentation. It preserves key order, duplicate keys, number spellings, and string escapes. It formats valid JSON regardless of the response media type. Empty bodies produce no output. Malformed, non-UTF-8, or oversized JSON exits 3 with a diagnostic on stderr and no body on stdout. The formatter accepts up to 8 MiB of input and applies the shared JSON depth and output limits. Valid JSON from non-2xx responses is still printed with exit 3. Choose this as the sole response output mode.

`--color auto|always|never` controls status, header and formatted body colors. Automatic color requires a terminal, honors `NO_COLOR` and skips `TERM=dumb`. Use `--color always` to force colors through a pipe. Styled body output escapes non-layout control characters and skips syntax colors above 1 MiB of formatted text. Raw `--body-stdout`, file output and machine `--json` never add ANSI styles.

Use `--pretty-xml` to print a UTF-8 XML response with four-space indentation. Documents with mixed element and text content or `xml:space="preserve"` retain their source layout. XML formatting accepts up to 512 KiB of input and 64 element levels. It rejects malformed XML and the literal `<!DOCTYPE` marker, even inside comments or CDATA, and disables external entity loading. Like JSON formatting, it requires exclusive stdout output, leaves empty bodies empty, and prints valid error bodies with exit 3.

Use `--no-follow` to return the first response for a live request or download. By default, Rill follows same-origin redirects. A stopped redirect retains its HTTP status and uses the existing non-2xx exit code. Downloads install a file only after a successful response.

Use `--max-redirects N` to follow at most 0–20 same-origin hops and `--show-redirects` to print each observed status, hop number, and decision reason on stderr. The trace omits URLs and headers. A stopped redirect exits 3. Cross-origin redirects stay stopped, including requests using explicit proxies, file TLS identities or encrypted sessions.

Use `--proxy URL` to choose an HTTP CONNECT (`http://`), TLS-wrapped HTTP CONNECT (`https://`), or SOCKS5 (`socks5://`) proxy for the ad-hoc request. The explicit configuration takes precedence over regular platform proxy selection and disables failover to a direct connection when that proxy fails. Repeat `--proxy-bypass DOMAIN` to exclude a domain through the platform proxy matcher. For proxy authentication, pair `--proxy-user USER` with `--proxy-password-file FILE`. Proxy credentials are configured on the proxy connection only. Rill rejects proxy URL userinfo and uses the platform configuration when `--proxy` is omitted. For an HTTPS proxy with a private issuer, use `--proxy-ca-cert FILE` to trust a bounded PEM or DER bundle for the proxy connection only. The proxy hostname still has to match its certificate. This option leaves origin TLS trust independent.

Use `--stdin` to read a UTF-8 body from a pipe or redirected file. It is an explicit alternative to `--data`, `--data-file`, `--binary-file` and `--form`. Input is capped at 1 MiB, read until EOF and subject to the request's `--timeout` as a separate input deadline. The body uses the same template expansion as inline text and works with offline preview.

Use repeatable `-H`/`--header name:value`, `-d`/`--data TEXT` or `--data-file FILE` (UTF-8, at most 1 MiB). Choose `--binary-file` to upload one file or `--form` to submit fields.

```sh
rill request PUT https://example.test/blob --binary-file ./image.bin
rill request POST https://example.test/upload --form 'title=Example' --form 'file@./image.bin'
rill request POST https://example.test/search --form 'q=Rill API' --form 'tag=swift' --form 'tag=cli'
```

A form with only text fields is URL-encoded. Adding a `NAME@PATH` field or `--multipart` selects multipart. Repeated names and field order are preserved. Paths are literal and files must be regular files. The complete binary or multipart upload is limited to 256 MiB. Body modes are mutually exclusive. Explicit GET and HEAD bodies use a dedicated HTTP/1.1 connection in the shared engine. An empty text body sends a length of zero. Omitted bodies have no payload length. Some intermediaries reject or ignore these requests. Repeated ordinary header values are combined in order. Sensitive, framing, singleton and file-backed headers must be unique.

Temporary `--env-var key=value` overrides saved environment values. The last occurrence wins, including empty values. `--timeout` accepts 1–300 seconds. A saved insecure profile requires `--allow-insecure`. For headless mTLS, use [explicit file TLS options](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files), including a single exact `--ssl-client-origin`. Choose either explicit file TLS or a saved `--tls` profile. Certificate maps are for collection file runs.

```sh
rill request GET https://example.test/archive --download ./archive.zip --json
```

`--download FILE` streams a successful GET into a private temporary file in the destination directory, then installs it atomically. The directory must exist. The limit is 256 MiB. Failed HTTP responses, incomplete transfers, size-limit failures and cancellation leave any existing destination intact. Use `--overwrite` to replace an existing file after a successful transfer.

Add `--resume-etag '"strong-tag"'` to resume an existing partial file. Supply the strong ETag from the representation that produced that prefix, including its quotes. Rill sends `Range` and `If-Range` with identity encoding. A 206 response must provide the same ETag, an exact range through the end of the representation, and the complete suffix. A 200 response restarts the transfer into a temporary file. The 256 MiB total limit still applies. Failed validation, cancellation, or a detected change to the original file preserves the existing destination.

Ordinary output is a redacted status, timing and byte summary. `--json` emits `schemaVersion: 1`, `status`, `duration` in seconds and `bodyBytes`. `--quiet` suppresses the summary. Use `--output FILE` for explicit raw response export, including on non-2xx responses, with the usual 16 MiB limit. Choose either `--output` or `--download`. Both protect workspace, body and TLS inputs from overwrite. Non-2xx and transport failures exit 3, invalid configuration exits 2, and cancellation exits 130. The command runs a single request with no saved hooks or assertions. Cookies are disabled unless an encrypted session is selected.

Use `--headers-stdout` for the HTTP status and all response headers, or repeat `--response-header NAME` to select headers by case-insensitive name. Add `--json` for a versioned object with `status` and a `headers` array of name/value pairs. Rill closes the response after receiving its headers. With redirects enabled it shows the final response. Use `--no-follow` to inspect the first redirect. Non-2xx responses still print their headers and exit 3. Header output can contain secrets such as cookies. Text output escapes control characters. This mode requires a live request and cannot be combined with a body destination or `--quiet`.

### Persist cookies across requests

```sh
(umask 077; openssl rand -hex 32 > ./session-key.txt)
rill request POST https://api.example.test/login --data-file ./login.json \
  --session ./cookies.rill --session-key-file ./session-key.txt
rill request GET https://api.example.test/me \
  --session ./cookies.rill --session-key-file ./session-key.txt --json
```

Rill supports opt-in cookie sessions for `request`, including streaming downloads. Use a dedicated random 32-byte key written as 64 hexadecimal digits. The key and any existing session must be regular, owner-only files. Rill creates the encrypted session and its lock with private permissions in an existing directory. Store the key separately from the session when sharing or backing up files.

The first completed request binds the session to its resolved scheme, host and port. Reusing it for a different origin exits 2 before sending. The native jar applies cookie path, Secure and expiry rules. A session retains ordinary server cookies across invocations, including cookies without an expiry. Request bodies and TLS credentials stay invocation-local. Header overrides and auth also stay invocation-local unless explicitly saved. Explicit Cookie headers and insecure TLS settings are rejected with a session. Non-Secure cookies on an explicitly selected HTTP origin travel over HTTP.

On verified HTTPS origins, repeat `--session-save-header NAME` to persist selected prepared header values. Use `--session-save-auth` for the prepared Authorization header. Header-based API keys can be selected by name. Query authentication and client TLS material stay invocation-local. Explicit headers or authentication on subsequent requests override saved values for that invocation unless selected for saving again. Saved values are encrypted with the cookies. Cookie-only files remain readable, and files containing persisted headers use the new session format.

The session is authenticated with AES-GCM and limited to 128 cookies and 256 KiB on disk. The key is supplied from its explicit file, with no Keychain lookup for session encryption. A concurrent invocation using the same file exits 2 before sending. Updates replace the prior encrypted file atomically. A completed HTTP error response can still set or expire cookies. Cancellation, transport failure and an unsuccessful session write preserve the previous session. The session is separate from Workbench and run-local cookie jars.

## HTTPie-style terminal commands

```sh
rill http --offline PROPFIND :8080/files X-Tag:one X-Tag:two
rill http --offline -pB :8080/people '[0][name]=Ada' '[2][active]:=true'
rill http --offline --multipart --boundary Demo :8080/upload title=Example 'part@./example.txt;filename=example.txt;type=text/plain'
rill https --check-status -F --all -vv example.test/items tag==one tag==two
rill http --manual
rill httpie cli export-args
```

**Treat terminal output as private.** These commands can print URLs, cookies, credentials and complete messages, including in offline mode. Use `rill request` for a masked summary and an explicit workspace, saved auth profile or test creation. Flags depend on the command. For example, `-d` means download under `http` and data under `request`. Run [the loopback exercises](https://github.com/alby-raju/Rill/blob/main/scripts/test-http-terminal.py) against a built CLI to check behavior. The [runtime guide](TERMINAL-INTEGRATION.md) covers external HTTPie plugins, session upgrades and update checks.

### Building requests

- `http` and `https` choose the default scheme for a bare host or localhost shortcut. Set `--default-scheme` to override it. Use `://example.test/path` with the default scheme, or `:8080/path` for localhost. An explicit scheme wins. Use `--path-as-is` to retain literal dot segments. Otherwise both the preview and sender resolve `.` and `..` while preserving repeated slashes and encoded separators. Only HTTP and HTTPS targets are accepted.
- The default method is GET, or POST with a body. Supply a custom method such as `propfind` before the URL. The sender uppercases the method. Use a full HTTP(S) URL to distinguish the destination from request items. For a single-label host followed by field assignments, write `http://intranet q==test` or `GET intranet q==test`. Rill rejects an ambiguous `intranet q==test` and accepts the explicit `localhost` shortcut. The terminal sender supports GET and HEAD bodies.
- Use `Header:value`, `Header;` for empty, `Header:` to suppress, and `Header:@file` for UTF-8 file contents. Quote shell punctuation. Repeated ordinary headers are separate lines. Duplicate framing, credential and singleton fields are refused. Use `--max-headers` for the response count, 1–10,000, with a separate 1 MiB header byte limit.
- Use `q==text`, `name=text` and `count:=42` for query, JSON string and typed JSON. The file forms are `==@`, `=@` and `:=@`. Quote an item such as `'text=\@literal'` to send a leading at sign without opening a file. Backslashes before `:`, `=`, `;` and `@` quote those characters. Header files lose surrounding whitespace and query files lose trailing LF bytes. Body text files keep newline bytes. File contents are not unescaped. Query items group repeated names in first-seen order and encode a space as `+`. Use `[]` to append, `[3]` to index, `[\3]` for a numeric object key, and backslash escapes for brackets or separators in keys. Gaps become nulls. Conflicting assignments fail. The field builder limits paths to 32 levels, indices to 9,999 and the encoded body to 1 MiB.
- Use `--raw TEXT`, `@file`, `-f` for forms, `--multipart` or `name@path` for file parts. Rill infers the file type from its extension. Override with `;type=` or `;filename=`. Use `\;` for a literal semicolon inside a path or filename. Input files must be regular files. A custom boundary may contain at most 70 token characters and must not occur in any part.
- Input pipes and redirected files supply bytes automatically unless `-I` is set. Buffered input files and stdin have a 32 MiB limit. Use `--chunked` with a live pipe for streaming uploads up to 256 MiB. Streaming stdin cannot be replayed across redirects. Asking to print the request body retains uploaded bytes in memory for the transcript. Use `-x` for deflate when smaller, or `-xx` to force compression. Compression buffers the input.

### Transport, authentication and sessions

```sh
rill https -A digest -a alice example.test/private
rill https --verify ./ca.pem --cert ./client.pem --cert-key ./client.key --cert-key-pass - example.test/me
rill https --session demo example.test/login
rill https --session-read-only demo example.test/me
```

Use `-a USER` to prompt on a controlling terminal or supply `USER:PASSWORD` for Basic or Digest. A trailing colon represents an empty password. With `-A bearer`, pass the token alone. An explicit `-A` or `--auth-type` requires `--auth`. To reuse session authentication, omit both flags. Values on the command line can appear in shell history or process listings. Automatic .netrc lookup is limited to verified HTTPS. Use `--ignore-netrc` or an explicit `--netrc-file`.

Server verification is on. `--verify CA_FILE` sets custom roots. `--verify no` explicitly disables verification. TLS defaults to 1.2 or newer. Invalid protocol choices fail in both offline and live mode. Offline validation does not read the certificate or test the backend cipher list. `--ssl tls1.2`, `--ssl tls1.3` and `--ciphers LIST` depend on system libcurl and its TLS backend. Private keys may be in a combined PEM or separate file. An encrypted PEM prompts on a controlling terminal. For supported encrypted PKCS#8 keys the terminal uses the shared in-memory key loader and passes the result directly to libcurl. Other encodings depend on the selected system TLS backend. No clear private-key file is created. Use `--cert-key-pass -` to request the prompt explicitly or `--cert-key-pass VALUE` to provide the passphrase directly. Previously saved Keychain profiles are available through `request`.

Repeat `--proxy http:http://localhost:8080` and `--proxy https:socks5://localhost:1080` to route by destination scheme. An unqualified proxy covers both schemes. Proxy URLs can use HTTP, HTTPS, SOCKS4, SOCKS4a, SOCKS5 or SOCKS5h. Use `socks5h` for proxy-side name resolution. A URL with `user:password@` supplies proxy credentials and can be visible in shell history. An explicit proxy overrides environment proxy and bypass settings. Use `--proxy-bypass` for explicit exclusions. Otherwise the sender reads `HTTP_PROXY` or `HTTPS_PROXY`, then `ALL_PROXY`, with exclusions from `NO_PROXY`. Lowercase environment names take precedence. If `REQUEST_METHOD` is set, the sender ignores uppercase `HTTP_PROXY` because CGI can derive it from an incoming header. Use `--proxy-ca-cert FILE` to provide private trust roots for an HTTPS proxy independently of server verification. The installed libcurl backend must support HTTPS proxies.

Use `--session NAME` for an origin-specific file or `--session ./path` for an explicit one. On a live request, `--session-read-only` initializes a missing session. Subsequent read-only requests leave the file unchanged. The session store encrypts cookies and eligible HTTPS request headers, including explicit Accept, User-Agent and Authorization values. HTTPS sessions can also retain Digest credentials for future challenge responses. Repeated eligible headers keep their value order. Digest and repeated-header files require a terminal sender that understands these records. A read-only send can override or suppress a stored field without changing it. `--offline` reads either session mode without writing a session, key or lock file. A missing session gives an empty preview in either mode. A CLI `Cookie:name=value` supplies origin-bound cookies with a root path. Use unique names, separated with semicolons. Overrides join the private cookie jar so server-issued replacements can take effect on redirects. Writable sessions save those cookies encrypted. The default key is a private file under the configuration directory. Use `--session-key-file` to select a separate protected key. Protect both files. These sessions stay bound to one origin. Use `rill httpie cli sessions --help` for [native masked inspection, edits and HTTPie JSON import](TERMINAL-INTEGRATION.md). Older HTTPie formats need an explicit runtime upgrade first.

Redirects stop by default. Use `--follow` and `--max-redirects` (default 30, maximum 100). An eligible cross-origin GET or HEAD starts with a fresh header set, without auth, cookies, .netrc or a body. TLS downgrades, client identities, session state and nondefault trust prevent cross-origin forwarding. The request timeout spans the redirect chain and accepts positive values up to 300 seconds. `--timeout=0` disables the deadline. `--max-redirects=0` removes the default 30-hop limit. The independent 100-hop ceiling, byte limits and cancellation still apply.

### Output and automation

- Interactive output includes response headers and body. A pipe receives body bytes by default. Choose message sections using `--print HBhbm` for request headers, request body, response headers, response body and metadata. Use `--history-print` with `--all` or verbose mode for intermediate responses. The last explicit `--body`, `--headers`, `--meta` or `--print` selector overrides verbose output regardless of flag order. Resetting any of those aliases clears the shared selector for the entire argument list. With `H` selected, live sends use captured request lines and headers, excluding proxy credentials and automatic .netrc authentication. Offline output shows prepared fields and cannot include a negotiated Digest response. Other controls include `--all`, `-v`, `-vv`, `-q`, `-qq`, `-h`, `-b`, `-m`, `--debug` and `--traceback`.
- Use `--pretty all|colors|format|none`, `--response-mime`, `--response-charset` and `--style NAME`. The sender accepts all HTTPie 3.2.4 style names. Run `--manual` for the list. Rill maps names, strings and literals to terminal ANSI colors for JSON, XML, HTML, JavaScript, CSS and URL-encoded forms. JSON formatting decodes Unicode escapes with either key-order setting. Sorting preserves repeated object keys in their original relative order. It detects JSON objects and arrays under text media types unless you explicitly override the response MIME type. XML formatting keeps the original declaration when present and uses the selected indent width. Use `bw` or `NO_COLOR` to disable colors. `--format-options` accepts comma-separated `json.indent:4,json.sort_keys:true,headers.sort:true,xml.indent:2,json.format:true,xml.format:true`. Use `--sorted` or `--unsorted` to control ordering. `--stream` supports raw output or line-by-line formatting. Event streams also select streaming. Formatted JSON `data:` records retain the SSE field prefix and event boundaries. For formatted text the response charset override takes precedence over the Content-Type charset. Redirected unformatted output preserves raw bytes unless a charset override requests decoding.
- `--output FILE` writes a response atomically, up to 16 MiB. `--download` allows 256 MiB, reports progress on stderr and selects a nonconflicting name from Content-Disposition or the URL on a terminal. Redirected downloads without an output path stream to stdout. Existing files are protected unless `--overwrite` or an explicit resume is requested.
- `--download --output FILE --continue` checks the existing prefix against the server and requires a strong ETag before requesting the suffix. Supply `--resume-etag '"tag"'` when you already know the original validator. Missing or invalid range evidence fails safely. Download continuation requires GET with redirects disabled.
- `--check-status` and download mode return 3, 4 and 5 for HTTP 3xx, 4xx and 5xx. With `--follow`, a final 3xx without a redirect returns 0. Reaching the redirect limit returns 6. Invalid TLS versions, missing explicit authentication, transport and other runtime failures return 1. Usage errors and timeouts return 2. Cancellation returns 130. `-q` hides ordinary output and `-qq` additionally suppresses runtime diagnostics.
- Set `default_options` to a JSON string array in `~/.config/rill/http/config.json`. `RILL_HTTP_CONFIG_DIR` selects another directory. For example, `{"default_options":["--pretty=none","--ignore-netrc"]}`. Use `--no-OPTION` to reset a setting and `--no-config` to disregard defaults. Keep the directory private and trusted. Defaults can affect the destination proxy and credential handling.
