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

# The KServe charts bundle separate upstream charts. Check the resource names
# that the OpenShift installer requires in each Argo CD application.
check_kserve_bundle() {
  local app="$1" verify_app="$2" kind="$3" chart expected actual
  chart="sources/$(yq -er ".apps.\"$app\".path" root/values.yaml)"
  expected="$(yq -er ".apps.\"$verify_app\".verify[].names[]?" root/values-openshift.yaml | sort)"
  actual="$(yq ".apps.\"$app\".valuesObject // {}" root/values.yaml |
    helm template "$app" "$chart" --namespace kserve-system -f - |
    yq -Nr "select(.kind == \"$kind\" and .spec.disabled != true) | .metadata.name" | sort)"
  diff -u <(echo "$expected") <(echo "$actual") || fail "$app: unexpected $kind objects"
  pass "$app renders all required $kind objects"
}

check_kserve_bundle kserve-crds kserve-crds CustomResourceDefinition
check_kserve_bundle kserve kserve-serving-runtimes ClusterServingRuntime

yq '.apps.kserve.valuesObject' root/values.yaml |
  helm template kserve "sources/$(yq -er '.apps.kserve.path' root/values.yaml)" -n kserve-system -f - |
  yq -Nr 'select(.kind == "ConfigMap" and .metadata.name == "inferenceservice-config") | .data.ingress' |
  yq -e '.disableIstioVirtualHost == true and .enableGatewayApi == false' >/dev/null ||
  fail "KServe must not require Istio or Gateway API"
pass "KServe disables Istio virtual hosts and Gateway API"

echo "All script tests passed."
