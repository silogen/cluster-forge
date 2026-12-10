#!/usr/bin/env bash
# Smoke test for the default profiles. Run it against the cluster
# after token-factory install. Set KEEP=1 to keep the test namespace.
# On a token-factory cluster run it with NAMESPACE=workbench: routing is on
# there, and an AIMService in a namespace without the project-id label gets
# no workload-id label and a routing error.
# The dummy image is public. Set PULL_SECRET_JSON to a docker config
# JSON when the registry of the image needs credentials. Set HF_TOKEN when
# the model of AIM_OBJECT is gated on Hugging Face. Set AIM_OBJECT to
# tests/aimservice-gpu.yaml for the GPU test.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NS="${NAMESPACE:-aims-test}"
AIM_TIMEOUT="${AIM_TIMEOUT:-15m}"
# The object under test. The GPU profile uses tests/aimservice-gpu.yaml.
AIM_OBJECT="${AIM_OBJECT:-$HERE/aimservice-dummy.yaml}"
NAME="$(yq -r .metadata.name "${AIM_OBJECT}")"
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

echo "== 1. the controllers are available"
# Not "pod --all": the catalog runs short-lived model discovery pods.
for ns in cert-manager kserve-system aim-system; do
  kubectl wait --for=condition=Available deployment --all --namespace "$ns" --timeout=5m >/dev/null \
    || fail "deployments in $ns are not available"
  ok "$ns"
done

echo "== 2. AIM CRDs"
count="$(kubectl get crd -o name | grep -c 'aim\.eai\.amd\.com$' || true)"
[ "$count" -eq 15 ] || fail "expected 15 AIM CRDs, found $count"
ok "15 AIM CRDs"

echo "== 3. AIMClusterRuntimeConfig default"
kubectl get aimclusterruntimeconfig default >/dev/null || fail "no AIMClusterRuntimeConfig default"
ok "AIMClusterRuntimeConfig default"

echo "== 4. test namespace"
# The aiwb chart owns the workbench namespace, so do not apply over it.
kubectl get namespace "$NS" >/dev/null 2>&1 || kubectl create namespace "$NS" >/dev/null
if [ -n "${PULL_SECRET_JSON:-}" ]; then
  kubectl create secret generic aim-pull --namespace "$NS" \
    --type=kubernetes.io/dockerconfigjson \
    --from-literal=.dockerconfigjson="$PULL_SECRET_JSON" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  ok "pull secret"
else
  echo "PULL_SECRET_JSON is not set, the image is pulled without credentials"
fi
if [ -n "${HF_TOKEN:-}" ]; then
  kubectl create secret generic hf-token --namespace "$NS" \
    --from-file=token=<(printf %s "$HF_TOKEN") \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  ok "hf-token secret"
fi

echo "== 5. apply the dummy service"
# aim-engine fails the model when a named pull secret does not exist, so the
# reference stays only when the secret was made in step 4.
if [ -n "${PULL_SECRET_JSON:-}" ]; then
  NS="$NS" yq '.metadata.namespace = strenv(NS)' "$AIM_OBJECT" | kubectl apply -f - >/dev/null
else
  NS="$NS" yq 'del(.spec.imagePullSecrets) | .metadata.namespace = strenv(NS)' \
    "$AIM_OBJECT" | kubectl apply -f - >/dev/null
fi

echo "== 6. wait for the service"
# aim-engine 0.2.6 sets InferenceServiceReady and Ready on both pipelines:
# the v1alpha1 template pipeline of the dummy object and the v1alpha2 profile
# pipeline of the GPU object. There is no RuntimeReady.
for cond in InferenceServiceReady Ready; do
  if ! kubectl wait --for=condition=$cond aimservice/$NAME --namespace "$NS" \
      --timeout="$AIM_TIMEOUT" >/dev/null; then
    kubectl get aimservice "$NAME" --namespace "$NS" -o json \
      | jq -r '.status.conditions[] | "  \(.type)=\(.status) \(.reason): \(.message)"' >&2
    fail "condition $cond did not become true"
  fi
  ok "$cond"
done

echo "== 7. call the model"
# The InferenceService name carries a suffix, so select by the AIMService name.
svc="$(kubectl get svc --namespace "$NS" \
  -l aim.eai.amd.com/service.name=$NAME,component=predictor -o name | head -n1)"
[ -n "$svc" ] || fail "no predictor service found"
kubectl port-forward --namespace "$NS" "$svc" 18080:80 >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
models=""
for _ in $(seq 1 30); do
  models="$(curl -sf "http://127.0.0.1:18080/v1/models")" && break
  sleep 2
done
# The served model name comes from the image recipe, so read it from the API.
model="$(echo "$models" | jq -r '.data[0].id // ""')"
[ -n "$model" ] || fail "the model endpoint listed no model"
body="$(curl -sf -X POST "http://127.0.0.1:18080/v1/chat/completions" \
  -H 'Content-Type: application/json' \
  -d "$(jq -nc --arg m "$model" '{model:$m,messages:[{role:"user",content:"hi"}],max_tokens:4}')")" \
  || fail "the chat completion request failed"
echo "$body" | jq -e '.choices | length > 0' >/dev/null || fail "no choices in the answer"
ok "chat completion"

echo "== 8. absence of components that the core does not install"
if [ "$NS" != aims-test ]; then
  echo "NAMESPACE is $NS, so this is not a minimal core cluster, step 8 is skipped"
else
for ns in seaweedfs-instance keda opentelemetry-system; do
  kubectl get namespace "$ns" >/dev/null 2>&1 && fail "namespace $ns exists"
done
kubectl get crd -o name | grep -Eq 'keda\.sh$|opentelemetry\.io$|seaweed\.seaweedfs\.com$' \
  && fail "CRDs of an optional component exist"
# The catalog starts model discovery Job pods all the time, so they do not
# count. aim-engine names the container of each discovery pod "discovery".
bad_pods() {
  kubectl get pods --all-namespaces \
    --field-selector=status.phase!=Running,status.phase!=Succeeded -o json \
    | jq -r '.items[]
             | select((.metadata.ownerReferences[0].kind == "Job"
                       and .spec.containers[0].name == "discovery") | not)
             | "\(.metadata.namespace)/\(.metadata.name) \(.status.phase)"'
}
for _ in $(seq 1 6); do
  bad="$(bad_pods)"
  [ -z "$bad" ] && break
  sleep 10
done
[ -z "$bad" ] || { echo "$bad" >&2; fail "pods are not Running or Succeeded"; }
ok "no unexpected components"
fi

echo "== 9. clean up"
if [ "${KEEP:-0}" = 1 ]; then
  echo "KEEP=1, namespace $NS stays"
elif [ "$NS" = aims-test ]; then
  kubectl delete namespace "$NS" --wait=false >/dev/null
else
  # A namespace that another release owns stays, only the test object goes.
  kubectl delete aimservice "$NAME" --namespace "$NS" --wait=false >/dev/null
fi
echo "SMOKE TEST PASSED"
