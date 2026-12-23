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

bash scripts/test/wait-for-crds-test.sh

# app_field <rendered root chart> <Application> <yq expression>
app_field() {
  yq -N "select(.kind == \"Application\" and .metadata.name == \"$2\") | $3" "$1"
}

for size in small medium large; do
  helm template root ./root -f root/values.yaml -f "root/values_${size}.yaml" > "${rendered}"

  crds_wave="$(app_field "${rendered}" aim-engine-crds '.metadata.annotations."argocd.argoproj.io/sync-wave"')"
  for consumer in aim-engine aim-cluster-model-source; do
    consumer_wave="$(app_field "${rendered}" "${consumer}" '.metadata.annotations."argocd.argoproj.io/sync-wave"')"
    [[ "${crds_wave}" -lt "${consumer_wave}" ]] \
      || fail "${size}: aim-engine-crds wave ${crds_wave} must be before ${consumer} wave ${consumer_wave}"
  done

  gate="$(app_field "${rendered}" aim-engine '.spec.sources[] | select(.path == "sources/wait-for-crds")')"
  [[ "$(yq '.helm.values | from_yaml | .application' <<<"${gate}")" == "aim-engine-crds" ]] \
    || fail "${size}: aim-engine must wait for the aim-engine-crds Application"
  [[ "$(yq '.repoURL + " " + .targetRevision' <<<"${gate}")" \
    == "$(app_field "${rendered}" aim-cluster-model-source '.spec.source.repoURL + " " + .spec.source.targetRevision')" ]] \
    || fail "${size}: the wait-for-crds source must come from the cluster-forge repository"

  [[ "$(app_field "${rendered}" aim-engine '.spec.sources[0].chart + " " + .spec.sources[0].helm.valueFiles[0]')" \
    == "aim-engine-chart values.yaml" ]] \
    || fail "${size}: aim-engine must keep its chart and its values file"
  [[ "$(app_field "${rendered}" aim-engine '.spec.sources[0].helm.parameters | length')" -gt 0 ]] \
    || fail "${size}: aim-engine must keep its helm parameters"
  [[ "$(app_field "${rendered}" aim-engine '.spec.source')" == "null" ]] \
    || fail "${size}: aim-engine must not set source and sources together"
  pass "${size}: aim-engine waits for the CRDs that aim-engine-crds installs"
done

helm template root ./root -f root/values.yaml -f root/values_small.yaml \
  --set-json 'enabledApps=["aim-engine"]' > "${rendered}"
[[ "$(app_field "${rendered}" aim-engine '.spec.sources')" == "null" ]] \
  || fail "aim-engine must not wait for an Application that is not enabled"
[[ "$(app_field "${rendered}" aim-engine '.spec.source.chart')" == "aim-engine-chart" ]] \
  || fail "aim-engine without the CRD Application must keep a single source"
pass "aim-engine has no wait when aim-engine-crds is not enabled"

if helm template root ./root -f root/values.yaml -f root/values_small.yaml \
  --set-json 'apps.aim-cluster-model-source.waitForCrds={"application":"aim-engine-crds"}' >/dev/null 2>&1; then
  fail "waitForCrds on an app without repoURL must fail the render"
fi
pass "waitForCrds on an app without repoURL fails the render"

helm template aim-engine sources/wait-for-crds --namespace aim-system \
  --set application=aim-engine-crds > "${rendered}"
[[ "$(yq -N 'select(.metadata.annotations."argocd.argoproj.io/hook" != "PreSync") | .kind' "${rendered}")" == "" ]] \
  || fail "wait-for-crds must render only PreSync hooks"
job_account="$(yq -N 'select(.kind == "Job") | .spec.template.spec.serviceAccountName' "${rendered}")"
[[ "$(yq -N 'select(.kind == "ServiceAccount") | .metadata.name' "${rendered}")" == "${job_account}" ]] \
  || fail "the wait-for-crds Job must use the ServiceAccount of the chart"
[[ "$(yq -N 'select(.kind == "Role") | .rules[0].resourceNames[0]' "${rendered}")" == "aim-engine-crds" ]] \
  || fail "the wait-for-crds Role must name only the Application that it reads"
[[ "$(yq -N 'select(.kind == "Role" or .kind == "RoleBinding") | .metadata.namespace' "${rendered}" | sort -u)" == "argocd" ]] \
  || fail "the wait-for-crds Role must be in the Argo CD namespace"
[[ "$(yq -N 'select(.kind == "Job") | .spec.template.spec.containers[0].env[] | select(.name == "APPLICATION") | .value' "${rendered}")" \
  == "aim-engine-crds" ]] || fail "the wait-for-crds Job must get the Application name"
[[ "$(yq -N 'select(.kind == "ConfigMap") | .data."wait-for-crds.sh"' "${rendered}")" \
  == "$(<sources/wait-for-crds/files/wait-for-crds.sh)" ]] \
  || fail "the wait-for-crds ConfigMap must hold the tested script"
if helm template aim-engine sources/wait-for-crds --namespace aim-system >/dev/null 2>&1; then
  fail "wait-for-crds must not render without an Application name"
fi
pass "wait-for-crds renders PreSync hooks that can read only what they check"

echo "All script tests passed."
