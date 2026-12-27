# OAuth client credentials from the terminal

Use `request` for a single call and `run` for a Postman or native file. Both can obtain a bearer token for a confidential client, send it to one HTTPS origin and renew it during the command. These options are available in development builds.

## Run without a workspace

Have the CI secret store set `RILL_OAUTH_SECRET_ORDERS_CI` in the process environment. On a Mac using zsh, you can also enter it privately for this shell session.

```zsh
read -rs 'RILL_OAUTH_SECRET_ORDERS_CI?OAuth client secret> '
echo
export RILL_OAUTH_SECRET_ORDERS_CI
```

Choose the token endpoint and the API origin separately. Replace these example addresses, client ID and scope with the values from your provider. This array works in zsh and Bash.

```sh
api=https://orders.example.test
oauth=(
  --oauth-endpoint https://identity.example.test/oauth/token
  --oauth-origin "$api"
  --oauth-client-id orders-bot
  --oauth-client-secret-name orders-ci
  --oauth-scope orders.read
)

rill request GET "$api/orders" "${oauth[@]}" --json
rill run ./orders.json --server "$api" "${oauth[@]}" --dry-run --show-origins
rill run ./orders.json --server "$api" "${oauth[@]}" --report ./results.json
rill run ./workspace.json --format native --collection Smoke \
  --server "$api" "${oauth[@]}" --detail
```

- `--oauth-client-secret-name orders-ci` selects `RILL_OAUTH_SECRET_ORDERS_CI`. The name uses 1–128 ASCII letters, digits, dots, hyphens or underscores. Rill uppercases it and replaces dots and hyphens with underscores. The credential must be nonempty and at most 64 KiB. Never put the credential itself in a flag or file.
- `--oauth-scope` is optional. Quote multiple space-separated scopes. Client authentication defaults to HTTP Basic. Add `--oauth-client-auth body` only if the provider requires form fields for the client ID and secret.
- `--oauth-origin` is an exact HTTPS origin with an optional port. It restricts where the token can go. `--server` changes the API destination of a file run and leaves the token endpoint alone. Omit `--server` if the requests already target the intended origin. Review the [selection](CLI-SELECTION.md) before overriding a collection that contacts several services.
- The selected requests must let Rill supply authorization. A competing auth method, Authorization header or Host override blocks the affected request. Use a dedicated selection for requests that require a different identity. Inline OAuth applies to every selected request, including requests whose collection auth is set to No Auth.
- Pass the OAuth options directly on the command line. A run config cannot choose a token endpoint, redirect credentials or turn on OAuth by itself. The OAuth client secret has its own environment prefix so a native file's named-secret templates cannot read it. Never bind that value separately to a request variable.

## Trust and renewal

Rill uses system trust for both connections by default. If the servers use private issuers, supply each CA bundle independently. Use the same file twice if the issuer is shared.

```sh
rill request "$api/orders" "${oauth[@]}" \
  --oauth-ca-cert ./identity-ca.pem --ca-cert ./api-ca.pem
```

The token endpoint accepts a PEM or DER CA bundle up to 1 MiB with at most 16 certificates. That bundle replaces the system roots for the token endpoint. Hostname and certificate validity checks remain active. Token requests use a separate session, refuse redirects and have a 30-second resource timeout and 64 KiB response limit. API client certificates, proxy flags and cookies stay on the API side. The token endpoint supports Basic or form authentication. It does not use a client certificate.

`request --offline` and `run --dry-run` defer credential and CA file access. They validate the declared OAuth settings and concrete destinations without contacting either service. Dynamic requests are checked again when prepared for sending. API redirects to another origin stop. Persistent request sessions, raw previews, saved auth profiles, `--save-test` and insecure TLS are incompatible with inline OAuth.

Rill requests a token immediately before the first eligible send. If the server returns a positive numeric `expires_in`, the next send renews the grant when 10% of the initial remaining lifetime or 30 seconds remains, whichever is shorter. With no expiry, each send obtains a fresh token. A failed renewal stops that send. Rill does not automatically replay a request on HTTP 401. Any configured run retries still apply.

Renewal repeats the client-credentials exchange. Rill discards any refresh token, following [RFC 6749 section 4.4.3](https://www.rfc-editor.org/rfc/rfc6749#section-4.4.3). The bearer syntax follows [RFC 6750 section 2.1](https://www.rfc-editor.org/rfc/rfc6750#section-2.1). The cache expires with the process. Inline grants stay out of Keychain, request templates and ordinary reports. Explicit raw output and extracted values can expose credentials echoed by an API.

When you finish testing in a shell, run `unset RILL_OAUTH_SECRET_ORDERS_CI` to clear the exported client secret.

## Save a token for a workspace

Use `oauth-client` only when you intend to store a token in the macOS Keychain. This separate command reads the client secret from a workspace named secret, or from `RILL_SECRET_ORDERS_CI` if the name is absent from the workspace. Supply a different name for the access token.

```sh
rill oauth-client --workspace ./workspace.json \
  --endpoint https://identity.example.test/oauth/token \
  --client-id orders-bot --client-secret-name orders-ci \
  --scope orders.read --save-secret orders-access --json
rill request https://orders.example.test/orders --workspace ./workspace.json \
  -H 'Authorization: Bearer {{secret:orders-access}}' --json
```

The command supports `--oauth-ca-cert` and `--oauth-client-auth` too. The JSON receipt contains `schemaVersion`, `stored` and an optional `expiresAt`. It omits the token. The workspace records the named secret's descriptor and macOS may prompt for Keychain access. Repeat the command to replace an expired token. Browser authorization with PKCE remains a desktop workflow.
