---
status: accepted
date: 2026-12-09
---

# The installer is a standalone binary, not a Spur CLI plugin

ADR-0001 made the installer a Spur CLI plugin, `spur aims`, that asked Spur
for the admin kubeconfig and for the GPUs of each node. The Spur plugin did
not become a product. Token Factory installs on a Kubernetes cluster that the
site gives: a cluster that cluster-bloom made, a Gardener shoot, or the
cluster of a partner.

We decided that the installer is the standalone binary `token-factory` in
`token-factory/installer/`. It reads a cluster-admin kubeconfig from
`--kubeconfig` or `KUBECONFIG`, and from nothing else. The directory `spur/`
is now `token-factory/`.

## Considered options

- Keep the Spur kubeconfig lookup as a fallback. Rejected: Token Factory does
  not target a Spur cluster, and a fallback that calls `sudo` on the machine
  of the operator is a surprise.
- Read the GPUs of each node from the node labels of the AMD GPU operator in
  place of Spur. Rejected for now: the labels exist only after the GPU
  operator is installed, so they cannot select the profile that installs it.

## Consequences

- An operator always gives the kubeconfig. The error message says how.
- `install` and `validate` no longer warn when the profile and the GPUs do not
  go together. ADR-0003 records the rule that the operator applies.
- The variable `SPUR_BIN` and the justfile recipe `node-install` are removed.
- The namespace `aims-system` and the ConfigMap `install-record` keep their
  names, so a cluster that the earlier binary installed can be upgraded and
  removed with the new binary. A profile with a new name needs its record key
  renamed first, see the README section "Upgrade".
