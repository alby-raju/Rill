# Troubleshoot HTTPS in the Rill CLI

Start with a read-only endpoint on the same HTTPS origin as the failing request.
Use the service's DNS name and port. Leave credentials off the first probe.

```sh
origin=https://api.example.test:8443
rill request GET "$origin/health" --no-follow
```

An HTTP status such as 401 means the TLS connection succeeded. Check the API's
authentication requirements next. If verification fails, the CLI prints a short
reason on stderr, for example `TLS [serverTrust]`. The hint omits URLs, certificate
subjects, file paths, credentials and raw system error text.

| Reason | What to check |
|---|---|
| `serverTrust` | Check the hostname and the server's intermediate chain. For a private issuer, get the approved CA bundle from the service administrator. |
| `oauthServerTrust` | Check the OAuth token endpoint separately. Use `--oauth-ca-cert FILE` for its private issuer. |
| `hostnameMismatch` | Use a DNS name covered by the certificate. If the service name is correct, ask the operator to reissue the certificate. |
| `certificateDate` or `certificateNotYetValid` | Check the local clock and the validity period of each certificate in the chain. Renew expired certificates. |
| `clientCertificateRequired` | Supply a client identity for the exact HTTPS origin, including any nondefault port. |
| `clientCertificateRejected` | Check the identity, expiry, intermediate certificates and issuers accepted by the server. |
| `identityUnavailable` | Check certificate and key pairing, the identity's configured origin or access to the saved Keychain identity. |
| `configuration` | Check the TLS profile and file settings. Input errors detected before execution have their own messages. |
| `handshake` | Confirm that the port accepts HTTPS, the TLS versions overlap and the server's client certificate requirements are met. |

Some transports report only a general verification or handshake failure. Rill
uses the specific reason when the transport provides it. A failed handshake
never triggers an automatic retry with verification disabled.

## Private CA and client certificate examples

```sh
rill request GET "$origin/health" --ca-cert ./team-ca.pem
rill run ./collection.json --env-var "baseUrl=$origin" --ca-cert ./team-ca.pem
rill request GET "$origin/health" --ca-cert ./team-ca.pem \
  --ssl-client-origin "$origin" --ssl-client-p12 ./client.p12 \
  --ssl-passphrase-file ./client-passphrase.txt
```

The collection example expects URLs built from `{{baseUrl}}`. The CA bundle replaces
the system roots for the entire file run. Add `--include-system-roots` if the run
also needs public issuers. Keep client keys and passphrase files private. See
[file TLS options](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files) for PEM pairs and maps.
For a saved request, use `rill run-request Health --tls Corporate` with a configured
profile. The terminal commands use `rill https --verify ./team-ca.pem "$origin/health"`
and can print raw response data.

## Reports and exit status

For `request`, `run` and saved request or collection runs, a TLS transport failure
exits 3. An invalid file configuration detected before sending exits 2. A report
can help locate the failing step in a multi-request run.

```sh
rill run ./collection.json --report ./results.json --report-format json --json
```

The JSON summary goes to stdout and diagnostics go to stderr. In the report,
look for `failureKind` equal to `tls` and the optional `tlsFailure` code on the
attempt. NDJSON attempt events include the same fields. Offline HTML, Markdown
and GitHub annotations show the code. JUnit and Allure include the guidance in
the failure message. A dry run checks declarations without negotiating
TLS. The `http` and `https` commands retain their [terminal exit codes](CLI-REQUESTS.md#output-and-automation)
and suppress error messages with `-qq`.
