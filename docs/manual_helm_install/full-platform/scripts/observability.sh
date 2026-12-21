#!/usr/bin/env bash
# Prometheus Operator CRDs 23.0.0 and the LGTM stack (cluster-forge otel-lgtm-stack/v1.0.8).
# The LGTM chart hardcodes storageClassName default and emits a Namespace, so this renders and applies it.
# Grafana reads Secret grafana-admin-credentials.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

forge="$(forge_dir)"

if [[ "${MKE_LAB}" == true ]] && kubectl get crd servicemonitors.monitoring.coreos.com >/dev/null 2>&1; then
  echo "Using the existing Prometheus Operator CRDs."
else
helm repo add --force-update prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update prometheus-community

helm upgrade --install prometheus-crds prometheus-community/prometheus-operator-crds \
  --version 23.0.0 \
  --namespace prometheus-system --create-namespace \
  --wait --timeout 6m
fi

apply_flags=(--server-side)
if [[ "${MKE_LAB}" != true ]]; then
  apply_flags+=(--force-conflicts)
fi

filter_exporters() {
  if [[ "${MKE_LAB}" == true ]]; then
    yq eval 'select(.metadata.name != "nodeexporter-prometheus-node-exporter" and .metadata.name != "nodeexporter-chrony-exporter")' -
  else
    cat
  fi
}

helm template otel-lgtm-stack "${forge}/sources/otel-lgtm-stack/v1.0.8" \
  --namespace otel-lgtm-stack \
  --set cluster.name="${DOMAIN}" \
  | sed "s|storageClassName: default|storageClassName: ${STORAGE_CLASS}|" \
  | filter_exporters \
  | kubectl apply "${apply_flags[@]}" --filename -

ksecret otel-lgtm-stack grafana-admin-credentials \
  --from-literal=username=admin \
  --from-literal=password="${GRAFANA_ADMIN_PASSWORD}"
