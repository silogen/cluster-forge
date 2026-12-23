#!/usr/bin/env bash
# Offline tests for hardwareFamilies in sources/aim-cluster-model-source.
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

# catalog <helm argument>... : the sources as one JSON object, name to spec.
# A repeated name is kept as a list, so a duplicate resource stays visible.
catalog() {
  helm template catalog sources/aim-cluster-model-source "$@" \
    | yq -N -o=json -I=0 'select(. != null)' \
    | jq -s -c -S 'group_by(.metadata.name)
        | map({key: .[0].metadata.name, value: (if length == 1 then .[0].spec else map(.spec) end)})
        | from_entries'
}

# families <name>... : the catalog for a list of families.
families() {
  catalog --set-json "hardwareFamilies=$(jq -c -n '$ARGS.positional' --args "$@")"
}

declare -A single
for family in instinct epyc radeon; do
  single["${family}"]="$(families "${family}")"
  repositories="$(jq -r '."aim-base-models".images | map(sub(":.*"; "")) | unique | join(" ")' \
    <<<"${single[${family}]}")"
  case "${family}" in
    instinct) expected="amdenterpriseai/aim-base" ;;
    *) expected="amdenterpriseai/aim-${family}-base" ;;
  esac
  [[ "${repositories}" == "${expected}" ]] \
    || fail "${family}: aim-base-models has ${repositories}, expected only ${expected}"
done
pass "a single family gets only its own base images"

for selection in "instinct epyc" "instinct radeon" "epyc radeon" "instinct epyc radeon"; do
  read -r -a selected <<<"${selection}"
  combined="$(families "${selected[@]}")"

  duplicates="$(jq -r '[to_entries[] | select(.value | type == "array") | .key] | join(" ")' <<<"${combined}")"
  [[ -z "${duplicates}" ]] || fail "${selection}: duplicate sources: ${duplicates}"

  # The expected catalog is each single-family catalog, with the base images in one source.
  expected="$(for family in "${selected[@]}"; do echo "${single[${family}]}"; done | jq -s -c -S '
    (map(."aim-base-models".images) | add) as $images
    | add
    | ."aim-base-models".images = $images')"
  [[ "$(jq -c -S 'del(."aim-base-models".maxModels)' <<<"${combined}")" \
    == "$(jq -c -S 'del(."aim-base-models".maxModels)' <<<"${expected}")" ]] \
    || fail "${selection}: the catalog is not the sum of the catalogs of its families"

  jq -e '."aim-base-models" | .maxModels >= (.images | length)' <<<"${combined}" >/dev/null \
    || fail "${selection}: aim-base-models.maxModels is less than the number of base images"
  pass "${selection}: one catalog without duplicate sources"
done

[[ "$(families epyc instinct)" == "$(families instinct epyc)" ]] \
  || fail "the order of the families must not change the catalog"
[[ "$(catalog --set-string 'hardwareFamilies=epyc\, instinct')" == "$(families epyc instinct)" ]] \
  || fail "a comma-separated string must give the same catalog as a list"
pass "the catalog does not depend on the order or the form of the selection"

jq -e '."aim-base-models".images | map(sub(":.*"; "")) | unique | length == 3' \
  <<<"$(catalog)" >/dev/null || fail "the unfiltered catalog must have the base images of three families"
pass "the unfiltered catalog has the base images of three families"

echo "All aim-catalog tests passed."
