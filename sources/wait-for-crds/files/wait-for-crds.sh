#!/usr/bin/env bash
# Copyright © Advanced Micro Devices, Inc., or its affiliates.
#
# SPDX-License-Identifier: MIT

# Waits until an Argo CD Application has applied its current source and the
# API server serves each CRD that the Application owns.
set -euo pipefail

: "${APPLICATION:?}" "${APPLICATION_NAMESPACE:?}"
TIMEOUT_SECONDS="${TIMEOUT_SECONDS:-3600}"
INTERVAL_SECONDS="${INTERVAL_SECONDS:-5}"

errors="$(mktemp)"
trap 'rm -f "${errors}"' EXIT

reason=""
application=""

application_synced() {
  if ! application="$(kubectl get applications.argoproj.io "${APPLICATION}" \
      -n "${APPLICATION_NAMESPACE}" -o json 2>"${errors}")"; then
    reason="$(<"${errors}")"
    return 1
  fi
  # Argo CD can compare an Application some minutes after its sync. A sync of
  # the source in spec that is newer than the comparison is then the proof.
  # comparedTo is the source that Argo CD compared last. Until it equals spec,
  # the sync status and the health describe the previous source.
  if ! reason="$(jq -r '
      def sources_of($status): if .spec.sources then $status.sources else $status.source end;
      sources_of(.spec) as $wanted
      | if .status.operationState.phase == "Succeeded"
          and sources_of(.status.operationState.syncResult // {}) == $wanted
          and (.status.operationState.finishedAt // "") > (.status.reconciledAt // "")
        then empty
        elif sources_of(.status.sync.comparedTo // {}) != $wanted then "status is for a previous source"
        elif .status.sync.status != "Synced" then "sync status is \(.status.sync.status)"
        elif .status.health.status != "Healthy" then "health is \(.status.health.status)"
        else empty end' <<<"${application}")"; then
    reason="cannot parse the Application"
    return 1
  fi
  [[ -z "${reason}" ]]
}

crds_served() {
  local names crds group_versions group_version served
  # requiresPruning marks a CRD that is not in the source and that Argo CD deletes.
  if ! names="$(jq -r '.status.resources[]?
      | select(.group == "apiextensions.k8s.io" and .kind == "CustomResourceDefinition")
      | select(.requiresPruning != true)
      | .name' <<<"${application}")" || [[ -z "${names}" ]]; then
    reason="it owns no CustomResourceDefinition"
    return 1
  fi
  # shellcheck disable=SC2086 # One argument for each CRD name.
  if ! crds="$(kubectl get customresourcedefinitions ${names} -o json 2>"${errors}")"; then
    reason="$(<"${errors}")"
    return 1
  fi
  # kubectl returns a list only when it gets more than one name.
  if ! crds="$(jq -c '.items // [.]' <<<"${crds}")"; then
    reason="cannot parse the CRDs"
    return 1
  fi

  if ! reason="$(jq -r '
      def has_condition($type): any(.status.conditions[]?; .type == $type and .status == "True");
      [ .[]
        | select(.metadata.deletionTimestamp != null
            or (has_condition("Established") | not)
            or (has_condition("NamesAccepted") | not))
        | .metadata.name ]
      | if length > 0 then "not established: \(join(", "))" else empty end' <<<"${crds}")"; then
    reason="cannot parse the CRD conditions"
    return 1
  fi
  [[ -z "${reason}" ]] || return 1

  # An established CRD can have a served version that discovery does not list yet.
  if ! group_versions="$(jq -r '[ .[] | .spec.group as $group
      | .spec.versions[] | select(.served) | "\($group)/\(.name)" ] | unique[]' <<<"${crds}")"; then
    reason="cannot parse the CRD versions"
    return 1
  fi
  for group_version in ${group_versions}; do
    if ! served="$(kubectl get --raw "/apis/${group_version}" 2>"${errors}")"; then
      reason="$(<"${errors}")"
      return 1
    fi
    if ! reason="$(jq -r --arg group_version "${group_version}" --argjson served "${served}" '
        ($group_version | split("/")) as [$group, $version]
        | [ .[]
            | select(.spec.group == $group and any(.spec.versions[]; .served and .name == $version))
            | .spec.names.plural
            | select(. as $plural | any($served.resources[]?; .name == $plural) | not) ]
        | if length > 0 then "discovery does not list: \($group_version) \(join(", "))" else empty end' \
        <<<"${crds}")"; then
      reason="cannot parse the discovery of ${group_version}"
      return 1
    fi
    [[ -z "${reason}" ]] || return 1
  done
}

deadline=$((SECONDS + TIMEOUT_SECONDS))
until application_synced && crds_served; do
  if ((SECONDS >= deadline)); then
    echo "Timed out after ${TIMEOUT_SECONDS}s. Application ${APPLICATION}: ${reason}" >&2
    exit 1
  fi
  echo "Waiting for Application ${APPLICATION}: ${reason}"
  sleep "${INTERVAL_SECONDS}"
done
echo "Application ${APPLICATION} is synced and the API server serves its CRDs."
