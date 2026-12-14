# GitHub Actions Workflows

This directory contains CI/CD workflows for cluster-forge.

## Workflow files

| Workflow | Trigger | Purpose |
|---|---|---|
| `helm-chart-checks.yaml` | `pull_request` | Validates Helm charts and Kyverno policy test coverage. |
| `pr-component-validation.yaml` | `pull_request` (path-filtered), `workflow_dispatch` | Validates SBOM/component sync when key files change. |
| `release-pipeline.yaml` | `workflow_dispatch` | Calculates or overrides a release version, creates a GitHub **prerelease**, and publishes SBOM. |
| `shellcheck.yaml` | `pull_request` | Runs ShellCheck on the shell scripts. |

## Workflow details

### `helm-chart-checks.yaml`

- Runs on PR events (`opened`, `synchronize`, `reopened`, `ready_for_review`, `converted_to_draft`).
- Validates `root` chart with all sizing values files (`values`, `values_small`, `values_medium`, `values_large`).
- Lints and templates Kyverno policy charts.
- Enforces Kyverno test coverage (test folder, `kyverno-test.yaml`, resource files, and policy mapping).
- Runs `kyverno test` against generated policy manifests.
- Includes a comprehensive coverage job to ensure all charts under `sources/kyverno-policies` are included in CI.

### `pr-component-validation.yaml`

- Runs on manual dispatch and PRs to `main` when these files change:
  - `sbom/components.yaml`
  - `root/values.yaml`
  - `sbom/*.sh`
- Installs `yq` and executes `sbom/validate-sync.sh`.
- Acts as a gate to keep SBOM/component definitions consistent.

### `release-pipeline.yaml`

- Manual workflow with optional input: `version_override` (leave empty to auto-calculate the next semver tag, or set any tag including a backport).
- Job `release`:
  - Checks out full history.
  - Computes next semantic version (`ietf-tools/semver-action`) unless `version_override` is set.
  - Generates SBOM via `sbom/generate-sbom.sh` and renames it to `sbom-<version>-<short-sha>.md`.
  - Packages `root/`, `scripts/`, and `sources/` into `release-enterprise-ai-<version>.tar.gz`.
  - Builds the `token-factory` binaries for `linux-amd64`, `linux-arm64` and `darwin-arm64` and writes `token-factory-sha256sum.txt`. It checks that the `linux-amd64` binary prints the release tag. A failed build stops the job before the release exists.
  - Creates a GitHub **prerelease** (`--prerelease`) with all assets on the same `gh release create` call. `gh` uploads the assets, then publishes. Immutable releases reject an asset added after publication.
  - Prereleases do not become GitHub Latest, so arbitrary tags from this workflow cannot replace the current Latest release.

### `shellcheck.yaml`

- Runs on each PR to `main`, with no path filter, so that it can be a required status check.
- Runs `shellcheck -S warning` on each `*.sh` file that git tracks, except the vendored charts in `sources/`.
- Fails on findings at the `warning` and `error` levels. Findings at the `info` and `style` levels do not fail the job.

## Operating notes

- PR workflows perform validation only and do not publish releases.
- Use **Actions -> Release Pipeline -> Run workflow** to cut a release.
- Set `version_override` when you need a specific tag. The result is still a prerelease.
