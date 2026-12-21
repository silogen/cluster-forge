<!--
Copyright © Advanced Micro Devices, Inc., or its affiliates.

SPDX-License-Identifier: MIT
-->

# aim-cluster-model-source

Helm chart that installs `AIMClusterModelSource` resources, selected by
`hardwareFamilies`:

| `hardwareFamilies` | Templates | What is installed |
|---|---|---|
| Empty (`[]`, chart default) | `templates/unfiltered.yaml`, `templates/instinct.yaml` | All Instinct model sources plus mixed bases (`aim-base`, `aim-epyc-base`, `aim-radeon-base`) |
| Non-empty list | `templates/profiles.yaml`, plus `templates/instinct.yaml` if the list has `instinct` | Only the listed families (see table below) |

`templates/instinct.yaml` holds the Instinct model sources for both cases.
`unfiltered.yaml` and `profiles.yaml` hold the `aim-base-models` base catalogs
and the other families. Keep base catalogs in plain YAML inside their family
block, because `docs/airgap/hauler.sh` reads them without Helm.

cluster-bloom injects a YAML list at install from `AIM_HARDWARE_FAMILY`. That
setting has no default and is injected only when set, so an install that leaves
it unset falls through to the chart default `[]` and takes the **unfiltered**
path. Clearing the list to `[]` in Gitea also selects `unfiltered.yaml`.

## `hardwareFamilies`

A YAML list (the primary form) or a comma-separated string. Allowed values:
`cpu`, `epyc`, `instinct`, `radeon`.

```yaml
hardwareFamilies:
  - epyc
  - instinct
```

| Family | Model sources | Base images | Notes |
|---|---|---|---|
| `instinct` | `amd-aim-instinct-` releases 0.11.1 through 2026.42.0, MI350P, Wan 2.2 and Whisper Large v3 | `aim-base` 0.11–0.13.1, 2026.9.0, 2026.9.1, 2026.15, 2026.16, 2026.22, 2026.26.0 | |
| `epyc` | `amd-aim-epyc-` releases 0.11.0, 0.13.0, 0.13.0-additions and 2026.7.0 | `aim-epyc-base` 0.11, 0.13, 2026.7.0 | 2026.7.0 models use preview tags |
| `radeon` | `amd-aim-radeon-` releases 0.12.0, 2026.11.0 and 2026.14.0 | `aim-radeon-base` 0.12, 2026.11.0 and `aim-radeon-vllm-omni-base` 2026.32.0 | 0.12.0 uses preview tags |
| `cpu` | — | — | Placeholder only; no `AIMClusterModelSource` is rendered |

`instinct` and `radeon` are GPU families; `cpu` and `epyc` are CPU inference
targets. Registry is `docker.io` (`amdenterpriseai`).

## Installing

This chart is normally driven by cluster-bloom via the `AIM_HARDWARE_FAMILY`
install flag, which injects the selected families as a YAML list into
`apps.aim-cluster-model-source.valuesObject.hardwareFamilies` (see the
cluster-forge `root` chart). No comma parsing is involved on that path — the
value travels as a structured list.

The full-platform Helm install uses the same selection.
`docs/manual_helm_install/full-platform/scripts/aim-catalog.sh` reads
`AIM_HARDWARE_FAMILY` and passes it to `hardwareFamilies`.

For a manual `helm` install, prefer a values file or pass a JSON list. A
comma-separated string also works because the chart splits it, but note that
Helm's `--set` and `--set-string` both treat a comma as a list separator and
will silently drop a multi-value string, so use `--set-json` for the list form:

```bash
helm install ... --set-json 'hardwareFamilies=["epyc","instinct"]'
```
