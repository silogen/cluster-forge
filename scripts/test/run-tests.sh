#!/usr/bin/env bash
# Offline tests for install helpers (no cluster required).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "${REPO_ROOT}"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

pass() {
  echo "PASS: $*"
}

test_help_exits_zero() {
  local script="$1"
  "${script}" --help >/dev/null
  pass "${script} --help"
}

test_help_exits_zero scripts/ai-gateway-webhook-health.sh
test_help_exits_zero scripts/platform-gates/run-all.sh

unknown_arg_status=0
scripts/ai-gateway-webhook-health.sh --not-a-flag >/dev/null 2>&1 || unknown_arg_status=$?
[[ "${unknown_arg_status}" -eq 2 ]] || fail "ai-gateway-webhook-health.sh unknown arg should exit 2"
pass "ai-gateway-webhook-health.sh rejects unknown flags"

rendered="$(mktemp)"
trap 'rm -f "${rendered}"' EXIT

helm template test sources/envoy-ai-gateway/v1.0.0 \
  --namespace envoy-ai-gateway-system \
  --set controller.mutatingWebhook.certManager.enable=true \
  > "${rendered}"

grep -q 'kind: MutatingWebhookConfiguration' "${rendered}" \
  || fail "envoy-ai-gateway render missing MutatingWebhookConfiguration"

grep -q 'cert-manager.io/inject-ca-from: envoy-ai-gateway-system/self-signed-cert-for-mutating-webhook' "${rendered}" \
  || fail "envoy-ai-gateway cert-manager path missing inject-ca-from annotation"

grep -q 'kind: Certificate' "${rendered}" \
  || fail "envoy-ai-gateway cert-manager path missing Certificate"

grep -q 'kind: Issuer' "${rendered}" \
  || fail "envoy-ai-gateway cert-manager path missing Issuer"

if grep -E '^[[:space:]]+caBundle:' "${rendered}" >/dev/null; then
  fail "envoy-ai-gateway cert-manager path must not embed clientConfig.caBundle"
fi
pass "envoy-ai-gateway cert-manager webhook path renders Certificate, Issuer, and inject-ca-from"

bash scripts/test/wait-for-api-resources-test.sh

# sync_wave <rendered root chart> <Application>
sync_wave() {
  yq -N "select(.kind == \"Application\" and .metadata.name == \"$2\")
    | .metadata.annotations.\"argocd.argoproj.io/sync-wave\"" "$1"
}

for size in small medium large; do
  helm template root ./root -f root/values.yaml -f "root/values_${size}.yaml" > "${rendered}"
  crds_wave="$(sync_wave "${rendered}" aim-engine-crds)"
  for consumer in aim-engine aim-cluster-model-source; do
    consumer_wave="$(sync_wave "${rendered}" "${consumer}")"
    [[ "${crds_wave}" -lt "${consumer_wave}" ]] \
      || fail "${size}: aim-engine-crds wave ${crds_wave} must be before ${consumer} wave ${consumer_wave}"
  done
  policies_wave="$(sync_wave "${rendered}" kyverno-policies-base)"
  [[ "${policies_wave}" -lt "$(sync_wave "${rendered}" aim-engine)" ]] \
    || fail "${size}: kyverno-policies-base must be before aim-engine"
  pass "${size}: the AIM Engine CRDs and the policies are before the operator"
done

# wait_policy <yq expression> : a field of the rendered aim-engine-wait-for-crds policy.
wait_policy() {
  yq -N "select(.kind == \"ClusterPolicy\" and .metadata.name == \"aim-engine-wait-for-crds\") | $1" "${rendered}"
}

helm template policies sources/kyverno-policies/base > "${rendered}"
init='.spec.rules[0].mutate.patchStrategicMerge.spec.initContainers[0]'
[[ "$(wait_policy '.metadata.annotations."pod-policies.kyverno.io/autogen-controllers"')" == "none" ]] \
  || fail "the wait policy must change only the Pod, not the Deployment"
[[ "$(wait_policy '.spec.rules[0].match.any[0].resources.kinds | join(",")')" == "Pod" ]] \
  || fail "the wait policy must match only Pods"
[[ "$(wait_policy "${init}.command[2]")" == "$(<sources/kyverno-policies/base/files/wait-for-api-resources.sh)" ]] \
  || fail "the init container must run the tested script"
required="$(wait_policy "${init}.env[] | select(.name == \"REQUIRED_API_RESOURCES\") | .value")"
[[ "$(wc -w <<<"${required}")" -eq "$(yq '.aimEngine.waitForApiResources.required | length' \
  sources/kyverno-policies/base/values.yaml)" ]] || fail "the init container must get each required resource"
for entry in ${required}; do
  [[ "${entry}" =~ ^[a-z0-9.-]+/v[a-z0-9]+/[a-z0-9]+$ ]] || fail "bad required resource: ${entry}"
done
token_volume="$(wait_policy "${init}.volumeMounts[0].name")"
[[ "$(wait_policy ".spec.rules[0].mutate.patchStrategicMerge.spec.volumes[] | select(.name == \"${token_volume}\")
  | .projected.sources[0].serviceAccountToken.path")" == "token" ]] \
  || fail "the init container must mount a service account token"
pass "the wait policy adds an init container that has the script, the resources and a token"

helm template policies sources/kyverno-policies/base \
  --set-json 'aimEngine.waitForApiResources.required=[]' > "${rendered}"
[[ -z "$(wait_policy '.metadata.name')" ]] || fail "an empty list must remove the wait policy"
pass "an empty list of required resources removes the wait policy"

echo "All script tests passed."
