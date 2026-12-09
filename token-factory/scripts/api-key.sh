#!/usr/bin/env bash
# Add or revoke an API key for the model routes of a Token Factory cluster.
#
#   scripts/api-key.sh add <client>     make a key for a new client and print
#                                       a curl example
#   scripts/api-key.sh revoke <client>  remove the key of the client
#
# Each entry of one Secret is a client name and its key. The SecurityPolicy
# workloads-api-key of the aiwb package names the Secret. Helm and Argo CD do
# not manage the Secret, so an upgrade does not change the keys.
set -euo pipefail

fail() { echo "$*" >&2; exit 1; }
[ $# -eq 2 ] || fail "usage: $0 add|revoke <client>"
action="$1"
client="$2"
# A valid Secret data key: not "." and not starting with "..".
[[ "$client" =~ ^[-._a-zA-Z0-9]+$ && "$client" != . && "$client" != ..* ]] \
  || fail "a client name has only letters, digits, '-', '_' and '.', and is not '.' and does not start with '..'"

policy="$(kubectl get securitypolicy -A -o json \
  | jq -c '[.items[] | select(.metadata.name == "workloads-api-key")][0] // empty')"
[ -n "$policy" ] \
  || fail "no SecurityPolicy workloads-api-key: the aiwb package must have modelAuth apiKey"
ns="$(printf '%s' "$policy" | jq -r .metadata.namespace)"
secret="$(printf '%s' "$policy" | jq -r '.spec.apiKeyAuth.credentialRefs[0].name')"

# The Secret goes through pipes only. A here-string can go through a
# temporary file.
current="$(kubectl get secret "$secret" -n "$ns" -o json 2>/dev/null \
  || jq -n --arg name "$secret" --arg ns "$ns" \
       '{apiVersion: "v1", kind: "Secret", type: "Opaque",
         metadata: {name: $name, namespace: $ns}, data: {}}')"
# replace sends the resourceVersion, so a change by somebody else in the
# meantime makes it fail and not get lost.
save() {
  if printf '%s' "$1" | jq -e .metadata.resourceVersion >/dev/null; then
    printf '%s' "$1" | kubectl replace -f - >/dev/null
  else
    printf '%s' "$1" | kubectl create -f - >/dev/null
  fi
}
has_client() { printf '%s' "$current" | jq -e --arg c "$client" '.data // {} | has($c)' >/dev/null; }

case "$action" in
  add)
    has_client && fail "client $client has a key. Revoke it first to make a new one."
    # Read the URL before the write, so that a failed lookup does not leave a
    # key in the Secret that nobody has seen.
    domain="$(kubectl get gateway https -n envoy-gateway-system \
      -o jsonpath='{.spec.listeners[?(@.name=="https")].hostname}')"
    domain="${domain#\*.}"
    route="$(kubectl get httproute -n "$ns" -l aim.eai.amd.com/service -o json | jq -r \
      '.items[0] // empty | "\(.metadata.namespace)/\(.metadata.labels["airm.silogen.ai/workload-id"])"')"
    key="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    # The key goes through the environment, not the command line of jq.
    save "$(printf '%s' "$current" | KEY="$key" jq --arg c "$client" '.data[$c] = (env.KEY | @base64)')"
    ;;
  revoke)
    has_client || fail "client $client has no key in secret $ns/$secret"
    save "$(printf '%s' "$current" | jq --arg c "$client" 'del(.data[$c])')"
    echo "The key of $client is removed. Envoy refuses it in a few seconds."
    exit 0
    ;;
  *) fail "usage: $0 add|revoke <client>" ;;
esac

echo "export API_KEY=$key"
echo
echo "# Client $client. Envoy accepts the key in a few seconds."
echo "# curl -k, because the default certificate is self-signed."
echo "curl -sk -H \"Authorization: Bearer \$API_KEY\" \\"
echo "  https://workloads.$domain/${route:-<namespace>/<workload-id>}/v1/models"
