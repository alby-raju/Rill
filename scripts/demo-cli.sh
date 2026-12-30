#!/bin/bash
# A self-contained walkthrough using synthetic requests and a disposable loopback server.
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
cli="$here/bin/rill"
if [[ ! -x "$cli" ]]; then cli="$here/../.build/development/Rill.app/Contents/Helpers/rill"; fi
if [[ -n "${RILL_BIN:-}" ]]; then cli=$RILL_BIN; fi
if [[ ! -x "$cli" ]]; then
  echo 'Build the app or set RILL_BIN to the path of a development CLI.' >&2
  exit 2
fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rill-demo.XXXXXXXX")
cleanup() {
  if [[ -n "$server" ]]; then
    kill -TERM "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
  fi
  rm -f "$tmp/routes.json" "$tmp/collection.json" "$tmp/server.json"
  rmdir "$tmp"
}
server=''
trap cleanup EXIT
trap 'exit 130' INT TERM
cat >"$tmp/routes.json" <<'JSON'
[
  {"method":"GET","path":"/health","delayMilliseconds":450,"status":200,"body":"ok"},
  {"method":"GET","path":"/me","delayMilliseconds":650,"status":200,"body":"Demo user",
   "requestHeaders":[{"name":"Authorization","value":"Bearer demo-only"}]},
  {"method":"GET","path":"/me","delayMilliseconds":500,"status":401,"body":"Unauthorized"},
  {"method":"POST","path":"/orders","delayMilliseconds":500,"status":201,"body":"Created"},
  {"method":"GET","path":"/orders","delayMilliseconds":450,"status":200,"body":"[]"}
]
JSON
cat >"$tmp/collection.json" <<'JSON'
{
  "info":{"name":"Local smoke test","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
  "auth":{"type":"bearer","bearer":[{"key":"token","value":"{{token}}"}]},
  "item":[
    {"name":"Health","request":{"method":"GET","url":"http://demo.invalid/health","auth":{"type":"noauth"}}},
    {"name":"Current user","request":{"method":"GET","url":"http://demo.invalid/me"}},
    {"name":"Create order","request":{"method":"POST","url":"http://demo.invalid/orders"}},
    {"name":"List orders","request":{"method":"GET","url":"http://demo.invalid/orders"}}
  ]
}
JSON
"$cli" mock-serve --routes "$tmp/routes.json" --port 0 --json >"$tmp/server.json" &
server=$!
for ((i = 0; i < 100; i++)); do
  if [[ -s "$tmp/server.json" ]]; then break; fi
  kill -0 "$server" || exit 3
  sleep 0.1
done
origin=$(/usr/bin/plutil -extract baseURL raw -o - "$tmp/server.json")
[[ "$origin" =~ ^http://127\.0\.0\.1:[0-9]+$ ]] || exit 3
args=(run "$tmp/collection.json" --server "$origin" --secret-env token=RILL_DEMO_TOKEN)
printf '\n  Local smoke test  ·  Four requests to a temporary server\n'
RILL_DEMO_TOKEN=demo-only "$cli" "${args[@]}" --progress always
printf '\n  Failure example  ·  One request with an invalid demo token and one retry\n'
code=0
RILL_DEMO_TOKEN=invalid "$cli" "${args[@]}" --request '/Current user' --retries 1 --progress always || code=$?
if [[ "$code" != 4 ]]; then
  echo "Expected exit 4 for the failed check. Received $code." >&2
  exit 1
fi
printf '  The intentional failure returned exit 4. Demo complete.\n'
