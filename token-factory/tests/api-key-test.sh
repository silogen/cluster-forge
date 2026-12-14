#!/usr/bin/env bash
# Offline test of scripts/api-key.sh with a stub kubectl. Needs jq, no
# cluster. The stub runs from TMPDIR, so TMPDIR must allow execution.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="$HERE/../scripts/api-key.sh"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

mkdir "$dir/bin"
cat > "$dir/bin/kubectl" <<'EOF'
#!/usr/bin/env bash
# Keeps the Secret in $STUB/secret.json. Set GATEWAY_FAILS=1 to fail the
# gateway lookup.
case "$1 $2" in
  "get securitypolicy") echo '{"items":[{"metadata":{"name":"workloads-api-key","namespace":"workbench"},
    "spec":{"apiKeyAuth":{"credentialRefs":[{"name":"model-api-keys"}]}}}]}' ;;
  "get secret") cat "$STUB/secret.json" 2>/dev/null ;;
  "create -f" | "replace -f") jq '.metadata.resourceVersion = "1"' > "$STUB/secret.json" ;;
  "get gateway") [ "${GATEWAY_FAILS:-0}" = 0 ] && echo '*.203.0.113.10.nip.io' ;;
  "get httproute") echo '{"items":[]}' ;;
  *) echo "stub kubectl: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$dir/bin/kubectl"
export PATH="$dir/bin:$PATH" STUB="$dir"
clients() { jq -c '.data | keys' "$dir/secret.json"; }

GATEWAY_FAILS=1 "$script" add alice >/dev/null 2>&1 && fail "add passed with a failed gateway lookup"
[ ! -e "$dir/secret.json" ] || fail "a failed gateway lookup wrote the Secret"
ok "a failed lookup writes nothing"

key="$("$script" add alice | sed -n 's/^export API_KEY=//p')"
[ "${#key}" = 64 ] || fail "add printed the key '$key', want 64 hex digits"
[ "$(jq -r '.data.alice | @base64d' "$dir/secret.json")" = "$key" ] || fail "the Secret does not hold the printed key"
ok "add prints the key that the Secret holds"

"$script" add alice >/dev/null 2>&1 && fail "a second add of alice passed"
ok "a second add refuses"

"$script" add bob >/dev/null
"$script" revoke alice >/dev/null
[ "$(clients)" = '["bob"]' ] || fail "after revoke the Secret holds $(clients)"
ok "revoke removes only that client"

for bad in . .. ..x 'a/b'; do
  "$script" add "$bad" >/dev/null 2>&1 && fail "the client name '$bad' was accepted"
done
ok "bad client names are refused"
echo "API KEY TEST PASSED"
