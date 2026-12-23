#!/usr/bin/env bash
# Offline tests for sources/wait-for-crds. A kubectl function serves the fixtures.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_ROOT}/sources/wait-for-crds/files/wait-for-crds.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

pass() {
  echo "PASS: $*"
}

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# A function, because a temporary directory can be mounted noexec.
# A file named <fixture>.first answers only the first call.
kubectl() {
  local file args="$*"
  case "${args}" in
    "get applications.argoproj.io "*) file=application.json ;;
    "get customresourcedefinitions "*) file=crds.json ;;
    "get --raw /apis/"*) file="discovery-${args##*/}.json" ;;
    *)
      echo "fake kubectl: unexpected arguments: $*" >&2
      return 2
      ;;
  esac
  if [[ "${file}" == crds.json && -f "${FIXTURES}/${file}" ]]; then
    local name
    for name in "${@:3:$#-4}"; do
      jq -e --arg name "${name}" 'any((.items // [.])[]; .metadata.name == $name)' \
        "${FIXTURES}/${file}" >/dev/null || {
        echo "Error from server (NotFound): customresourcedefinitions \"${name}\" not found" >&2
        return 1
      }
    done
  fi
  if [[ -f "${FIXTURES}/${file}.first" ]]; then
    cat "${FIXTURES}/${file}.first"
    rm "${FIXTURES}/${file}.first"
  elif [[ -f "${FIXTURES}/${file}" ]]; then
    cat "${FIXTURES}/${file}"
  else
    echo "Error from server (NotFound): ${file}" >&2
    return 1
  fi
}
export -f kubectl

# new_case <name> : a ready Application that owns two CRDs, both served.
new_case() {
  FIXTURES="${WORK}/$1"
  mkdir -p "${FIXTURES}"
  cat > "${FIXTURES}/application.json" <<'EOF'
{
  "spec": {"source": {"repoURL": "registry.example", "chart": "crds-chart", "targetRevision": "0.2.8"}},
  "status": {
    "sync": {
      "status": "Synced",
      "comparedTo": {"source": {"repoURL": "registry.example", "chart": "crds-chart", "targetRevision": "0.2.8"}}
    },
    "health": {"status": "Healthy"},
    "resources": [
      {"group": "apiextensions.k8s.io", "kind": "CustomResourceDefinition", "name": "aimartifacts.aim.eai.amd.com"},
      {"group": "apiextensions.k8s.io", "kind": "CustomResourceDefinition", "name": "aimservices.aim.eai.amd.com"}
    ]
  }
}
EOF
  cat > "${FIXTURES}/crds.json" <<'EOF'
{
  "items": [
    {
      "metadata": {"name": "aimartifacts.aim.eai.amd.com"},
      "spec": {
        "group": "aim.eai.amd.com",
        "names": {"plural": "aimartifacts"},
        "versions": [{"name": "v1alpha1", "served": true}, {"name": "v1alpha2", "served": true}]
      },
      "status": {"conditions": [
        {"type": "NamesAccepted", "status": "True"},
        {"type": "Established", "status": "True"}
      ]}
    },
    {
      "metadata": {"name": "aimservices.aim.eai.amd.com"},
      "spec": {
        "group": "aim.eai.amd.com",
        "names": {"plural": "aimservices"},
        "versions": [{"name": "v1alpha1", "served": false}, {"name": "v1alpha2", "served": true}]
      },
      "status": {"conditions": [
        {"type": "NamesAccepted", "status": "True"},
        {"type": "Established", "status": "True"}
      ]}
    }
  ]
}
EOF
  echo '{"resources": [{"name": "aimartifacts"}, {"name": "aimartifacts/status"}]}' \
    > "${FIXTURES}/discovery-v1alpha1.json"
  echo '{"resources": [{"name": "aimartifacts"}, {"name": "aimservices"}]}' \
    > "${FIXTURES}/discovery-v1alpha2.json"
}

# edit <fixture> <jq filter> : change one fixture of the current case.
edit() {
  jq "$2" "${FIXTURES}/$1" > "${FIXTURES}/$1.tmp"
  mv "${FIXTURES}/$1.tmp" "${FIXTURES}/$1"
}

# run_gate [timeout seconds] : run the script, keep its output and exit status.
run_gate() {
  status=0
  output="$(FIXTURES="${FIXTURES}" APPLICATION=aim-engine-crds APPLICATION_NAMESPACE=argocd \
    TIMEOUT_SECONDS="${1:-0}" INTERVAL_SECONDS=0 \
    bash "${SCRIPT}" 2>&1)" || status=$?
}

expect_ready() {
  run_gate "${2:-0}"
  [[ "${status}" -eq 0 ]] || fail "$1: expected exit 0, got ${status}: ${output}"
  pass "$1"
}

expect_blocked() {
  run_gate
  [[ "${status}" -eq 1 ]] || fail "$1: expected exit 1, got ${status}: ${output}"
  grep -qF -- "$2" <<<"${output}" || fail "$1: expected '$2' in: ${output}"
  pass "$1"
}

new_case ready
expect_ready "passes when the Application is synced and its CRDs are served"

new_case stale
edit application.json '.status.sync.comparedTo.source.targetRevision = "0.2.7"'
expect_blocked "blocks while the status is for a previous source" "previous source"

new_case out-of-sync
edit application.json '.status.sync.status = "OutOfSync"'
expect_blocked "blocks while the Application is out of sync" "OutOfSync"

new_case unhealthy
edit application.json '.status.health.status = "Progressing"'
expect_blocked "blocks while the Application is not healthy" "Progressing"

new_case no-status
edit application.json 'del(.status)'
expect_blocked "blocks when the Application has no status" "previous source"

new_case no-crds
edit application.json '.status.resources = [{"group": "", "kind": "ConfigMap", "name": "x"}]'
expect_blocked "blocks when the Application owns no CRD" "owns no CustomResourceDefinition"

new_case not-established
edit crds.json '.items[1].status.conditions[1].status = "False"'
expect_blocked "blocks while a CRD is not established" "aimservices.aim.eai.amd.com"

new_case names-rejected
edit crds.json '.items[0].status.conditions[0].status = "False"'
expect_blocked "blocks while a CRD name is not accepted" "aimartifacts.aim.eai.amd.com"

new_case terminating
edit crds.json '.items[0].metadata.deletionTimestamp = "2026-12-23T08:00:00Z"'
expect_blocked "blocks while a CRD is terminating" "aimartifacts.aim.eai.amd.com"

new_case not-served
edit discovery-v1alpha2.json '.resources = [{"name": "aimservices"}]'
expect_blocked "blocks while a served version is not in discovery" "aim.eai.amd.com/v1alpha2 aimartifacts"

new_case unread-application
rm "${FIXTURES}/application.json"
expect_blocked "blocks when the Application cannot be read" "NotFound"

new_case unread-crd
rm "${FIXTURES}/crds.json"
expect_blocked "blocks when a CRD cannot be read" "NotFound"

new_case one-crd
edit application.json '.status.resources |= .[:1]'
edit crds.json '.items[0]'
expect_ready "passes for an Application that owns one CRD"

new_case pruned-crd
edit application.json '.status.resources += [{"group": "apiextensions.k8s.io",
  "kind": "CustomResourceDefinition", "name": "aimservicetemplates.aim.eai.amd.com", "requiresPruning": true}]'
expect_ready "ignores a CRD that the Application removes"

new_case missing-crd
edit application.json '.status.resources += [{"group": "apiextensions.k8s.io",
  "kind": "CustomResourceDefinition", "name": "aimprofiles.aim.eai.amd.com"}]'
expect_blocked "blocks when a CRD of the Application does not exist" "aimprofiles.aim.eai.amd.com"

# Argo CD compared the Application before the sync, and not yet after it.
stale_comparison='
  .status.sync.status = "OutOfSync"
  | .status.reconciledAt = "2026-12-23T09:29:50Z"
  | .status.operationState = {"phase": "Succeeded", "finishedAt": "2026-12-23T09:29:51Z",
      "syncResult": {"source": .spec.source}}'

new_case sync-after-comparison
edit application.json "${stale_comparison}"
expect_ready "passes when the sync of the current source is newer than the comparison"

new_case sync-after-comparison-no-crd
edit application.json "${stale_comparison}"
edit crds.json '.items[1].status.conditions[1].status = "False"'
expect_blocked "blocks after a newer sync while a CRD is not established" "aimservices.aim.eai.amd.com"

new_case sync-of-previous-source
edit application.json "${stale_comparison}"' | .spec.source.targetRevision = "0.2.9"'
expect_blocked "blocks when the newer sync was for a previous source" "previous source"

new_case comparison-after-sync
edit application.json "${stale_comparison}"' | .status.reconciledAt = "2026-12-23T09:34:33Z"'
expect_blocked "blocks when the comparison is newer than the sync" "OutOfSync"

new_case sync-running
edit application.json "${stale_comparison}"' | .status.operationState = {"phase": "Running"}'
expect_blocked "blocks while a sync runs" "OutOfSync"

new_case multi-source-sync-after-comparison
edit application.json '
  .spec = {"sources": [{"repoURL": "a", "targetRevision": "2"}, {"repoURL": "b", "ref": "values"}]}
  | .status.sync = {"status": "OutOfSync",
      "comparedTo": {"source": {"repoURL": ""}, "sources": [{"repoURL": "a", "targetRevision": "1"}]}}
  | .status.reconciledAt = "2026-12-23T09:29:50Z"
  | .status.operationState = {"phase": "Succeeded", "finishedAt": "2026-12-23T09:29:51Z",
      "syncResult": {"source": {"repoURL": ""}, "sources": .spec.sources}}'
expect_ready "passes for a multi-source Application with a newer sync"

new_case multi-source
edit application.json '
  .spec = {"sources": [{"repoURL": "a", "targetRevision": "1"}, {"repoURL": "b", "ref": "values"}]}
  | .status.sync.comparedTo = {"source": {"repoURL": ""}, "sources": .spec.sources}'
expect_ready "passes for a multi-source Application"

new_case multi-source-stale
edit application.json '
  .spec = {"sources": [{"repoURL": "a", "targetRevision": "2"}]}
  | .status.sync.comparedTo = {"source": {"repoURL": ""}, "sources": [{"repoURL": "a", "targetRevision": "1"}]}'
expect_blocked "blocks a multi-source Application with a stale status" "previous source"

new_case becomes-ready
jq '.status.sync.status = "OutOfSync"' "${FIXTURES}/application.json" > "${FIXTURES}/application.json.first"
expect_ready "passes when the Application becomes ready before the timeout" 30

echo "All wait-for-crds tests passed."
