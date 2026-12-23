#!/usr/bin/env bash
# Copyright © Advanced Micro Devices, Inc., or its affiliates.
#
# SPDX-License-Identifier: MIT

# Waits until API discovery lists each resource in REQUIRED_API_RESOURCES.
# An entry is <group>/<version>/<resource>.
#
# Kyverno reads a command substitution and double braces in a policy as its
# own expressions. Do not use them in this file.
set -euo pipefail

: "${REQUIRED_API_RESOURCES:?}"
TOKEN_DIRECTORY="${TOKEN_DIRECTORY:-/var/run/secrets/wait-for-api-resources}"
INTERVAL_SECONDS="${INTERVAL_SECONDS:-5}"

# served <group>/<version>/<resource> : true when discovery lists the resource.
served() {
  local token=""
  read -r token < "${TOKEN_DIRECTORY}/token"
  curl --fail --silent --show-error --max-time 10 \
    --cacert "${TOKEN_DIRECTORY}/ca.crt" \
    --header "Authorization: Bearer ${token}" \
    "https://kubernetes.default.svc/apis/${1%/*}" \
    | jq -r '.resources[].name' | grep -xF -- "${1##*/}" > /dev/null
}

while true; do
  waiting_for=""
  for entry in ${REQUIRED_API_RESOURCES}; do
    served "${entry}" || waiting_for+=" ${entry}"
  done
  [[ -n "${waiting_for}" ]] || break
  echo "Waiting for API resources:${waiting_for}"
  sleep "${INTERVAL_SECONDS}"
done
echo "The API server serves each required resource."
