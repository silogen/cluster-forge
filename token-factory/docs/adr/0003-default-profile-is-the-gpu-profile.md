---
status: accepted
date: 2026-09-17
---

# The default profile is the GPU profile, and the operator selects `-cpu`

`token-factory install` with no profile name installs `default`, the profile
for AMD Instinct GPUs. It holds the AMD GPU operator, turns the accelerator
detector on and takes the Instinct family of the catalog. `--no-gpu` adds
`-cpu` to the profile name, so `install --no-gpu` installs `default-cpu` and
`install token-factory --no-gpu` installs `token-factory-cpu`. The flag is refused when the name
already ends with `-cpu`.

The installer never selects a profile on its own. The GPU profile supports
Instinct only. On a cluster with no GPU, or on a node with another AMD GPU,
the `-cpu` profile is the supported choice.

The installer before 2026-09-17 had CPU as the default and selected the GPU
profile from the node resources. That auto-selection existed only because the
default was CPU and the GPU case had to be found. A product that runs on AMD
GPUs installs for AMD GPUs by default, and "no GPU" is then a choice that the
operator makes, not one that the installer guesses.

From 2026-09-17 to 2026-12-09, `install` and `validate` read the GPUs of each
node from Spur and printed a warning when the profile and the GPUs did not go
together. The warning never changed the name and never stopped the command.
It was removed with the Spur dependency, see ADR-0008. A Kubernetes cluster
has no common GPU list that could replace it.

## Considered options

- Keep CPU as the default and select the GPU profile from the node resources.
  Rejected: with GPU as the default the selection has no job left, and a
  selection that changes the name in silence hides a choice that the operator
  must know about.
- Refuse the install when the profile and the GPUs do not go together.
  Rejected: the operator can know more than a scan, for example a node that
  has not joined the cluster yet, and a refusal takes that choice away.

## Consequences

- A cluster with no GPU needs `--no-gpu`. Without it, `default` installs the
  GPU operator, and the catalog discovery pulls every Instinct model image,
  which fills a small disk.
- Each GPU profile needs a `-cpu` twin, see ADR-0004.
