<!--
Copyright © Advanced Micro Devices, Inc., or its affiliates.

SPDX-License-Identifier: MIT
-->

# aim-cluster-model-source

This Helm chart installs `AIMClusterModelSource` resources from `docker.io/amdenterpriseai`.

## `hardwareFamilies`

The default `[]` renders `templates/unfiltered.yaml` and the shared Instinct
block in `templates/profiles.yaml`. It includes Instinct models and base
images for Instinct, EPYC and Radeon. It does not include EPYC or Radeon models.

For a family profile, select **one** family. The chart accepts a list or a
comma-separated string, but each of `epyc`, `instinct` and `radeon` renders
its own `AIMClusterModelSource/aim-base-models`. Combining them creates
duplicate resources.

```yaml
hardwareFamilies:
  - epyc
```

| Family | Example model source | Base image |
|---|---|---|
| `instinct` | `amd-aim-instinct-2026.9.0` (profile only) | `aim-base` |
| `epyc` | `amd-aim-epyc-2026.7.0` | `aim-epyc-base` |
| `radeon` | `amd-aim-radeon-2026.11.0` | `aim-radeon-base` |
| `cpu` | Placeholder. Renders no sources. | None |

## Installing

When `AIM_HARDWARE_FAMILY` is set, cluster-bloom writes a YAML list to
`apps.aim-cluster-model-source.valuesObject.hardwareFamilies`. Otherwise
the root chart uses `[]`.

The full-platform Helm install uses the same selection.
`docs/manual_helm_install/full-platform/scripts/aim-catalog.sh` reads
`AIM_HARDWARE_FAMILY` and passes it to `hardwareFamilies`.

To inspect a profile from the repository root:

```bash
helm template catalog sources/aim-cluster-model-source --set-json 'hardwareFamilies=["epyc"]'
```
