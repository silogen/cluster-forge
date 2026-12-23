#!/usr/bin/env bash
# Offline tests for the init container script of the aim-engine-wait-for-crds
# policy. A curl function serves the fixtures.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_ROOT}/sources/kyverno-policies/base/files/wait-for-api-resources.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

pass() {
  echo "PASS: $*"
}

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# A function, because a temporary directory can be mounted noexec. It serves
# <group>_<version>.json, and a file with the suffix .first only one time.
curl() {
  local url="${*: -1}" file
  [[ "$*" == *"Authorization: Bearer test-token"* ]] || {
    echo "curl: (22) The requested URL returned error: 401" >&2
    return 22
  }
  file="${url#*/apis/}"
  file="${FIXTURES}/${file//\//_}.json"
  if [[ -f "${file}.first" ]]; then
    cat "${file}.first"
    rm "${file}.first"
  elif [[ -f "${file}" ]]; then
    cat "${file}"
  else
    echo "curl: (22) The requested URL returned error: 404" >&2
    return 22
  fi
}
export -f curl

# new_case <name> : discovery that lists two resources of one group version.
new_case() {
  export FIXTURES="${WORK}/$1"
  mkdir -p "${FIXTURES}"
  echo test-token > "${FIXTURES}/token"
  echo '{"resources": [{"name": "aimartifacts"}, {"name": "aimartifacts/status"}, {"name": "aimservices"}]}' \
    > "${FIXTURES}/aim.eai.amd.com_v1alpha2.json"
}

# run_wait <required resources> : run the script for a maximum of 2 seconds.
run_wait() {
  status=0
  output="$(TOKEN_DIRECTORY="${FIXTURES}" INTERVAL_SECONDS=0.2 \
    REQUIRED_API_RESOURCES="$1" timeout 2 bash "${SCRIPT}" 2>&1)" || status=$?
}

expect_ready() {
  run_wait "$2"
  [[ "${status}" -eq 0 ]] || fail "$1: expected exit 0, got ${status}: ${output}"
  pass "$1"
}

# The script has no timeout. Exit status 124 shows that it still waited.
expect_waiting() {
  run_wait "$2"
  [[ "${status}" -eq 124 ]] || fail "$1: expected the script to wait, got exit ${status}: ${output}"
  grep -qF -- "$3" <<<"${output}" || fail "$1: expected '$3' in: ${output}"
  pass "$1"
}

served="aim.eai.amd.com/v1alpha2/aimartifacts aim.eai.amd.com/v1alpha2/aimservices"

# Kyverno resolves these in a policy, and the policy holds the script.
if grep -nE '\$\(|\{\{' "${SCRIPT}"; then
  fail "the script must not have a command substitution or double braces"
fi
pass "the script has no expression that Kyverno resolves"

new_case ready
expect_ready "passes when discovery lists each required resource" "${served}"

new_case not-served
expect_waiting "waits for a resource that discovery does not list" \
  "${served} aim.eai.amd.com/v1alpha2/aimprofiles" "aim.eai.amd.com/v1alpha2/aimprofiles"

new_case subresource-only
expect_waiting "does not accept a subresource as the resource" \
  "aim.eai.amd.com/v1alpha2/status" "aim.eai.amd.com/v1alpha2/status"

new_case version-not-served
expect_waiting "waits for a group version that the API server does not serve" \
  "${served} aim.eai.amd.com/v1alpha3/aimservices" "aim.eai.amd.com/v1alpha3/aimservices"

new_case no-access
echo other-token > "${FIXTURES}/token"
expect_waiting "waits when the API server refuses the request" "${served}" "aim.eai.amd.com/v1alpha2/aimartifacts"

new_case becomes-ready
mv "${FIXTURES}/aim.eai.amd.com_v1alpha2.json" "${FIXTURES}/keep.json"
echo '{"resources": [{"name": "aimservices"}]}' > "${FIXTURES}/aim.eai.amd.com_v1alpha2.json.first"
mv "${FIXTURES}/keep.json" "${FIXTURES}/aim.eai.amd.com_v1alpha2.json"
expect_ready "continues when the resources become served" "${served}"
grep -qF "Waiting for API resources: aim.eai.amd.com/v1alpha2/aimartifacts" <<<"${output}" \
  || fail "the script must tell which resource it waits for: ${output}"

echo "All wait-for-api-resources tests passed."
