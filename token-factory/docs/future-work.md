# Future work for Token Factory

These items are out of scope for the first release of Token Factory.

## Suggested next items

The list is in order of priority. The first items block a release or a test
on a real cluster. The last items are requests to other teams.

1. Test the branch again on a CPU-only node and on a GPU node. The last CPU
   round ran on 2026-09-17, before the move to aim-engine 0.2.6 and
   aiwb-chart 2.0.4-rc.1. A single-node GPU round passed on 2026-09-28.
2. Make the kserve install retry wait for the webhook Deployment. See
   [Open items](#open-items). A cold single node fails the first install.
3. Give step 8 of `tests/smoke.sh` a namespace list, so that `just
   smoke-gpu` passes on a GPU cluster.
4. Copy `ghcr.io/silogen/aim-dummy` to `amdenterpriseai`.
5. Send the requests to the aim-engine team as one issue: the GPU activity
   call in its own try block, the node affinity of the CPU detector, a value
   that stops the Gateway and HTTPRoute watch, and a cache access mode that
   follows `caching.mode: Dedicated`.
6. Send the requests to the AIWB team as one issue: a switch that stops the
   `OpenTelemetryCollector` object, an optional reference to
   `minio-credentials`, and the rename of the `keycloak` values block to
   `oidc`.
7. A profile override file for the installer, `--values <file>`.
8. Tell the core team that ai-gateway-discovery closes the model routes of
   a namespace only in the last step of its reconcile. When an earlier step
   fails, for example the `InferencePool` or the `AIGatewayRoute`, the
   `workloads-extauth` policy is not made and the routes stay open. See
   [ADR 0007](adr/0007-dex-token-on-the-model-routes-of-the-demo.md).

## Open items

- The kubelet of k0s keeps the default `serializeImagePulls: true`, so a
  node pulls one image at a time. On a cold GPU node, the discovery pods of an
  AIM catalog pull about 250 GB of model images, and a small image that a
  later package needs, for example `postgres:17-alpine`, waits behind that
  queue for more than 10 minutes. The installer waits while a pull makes
  progress, so the install passes, but it takes longer. A cluster that sets
  `serializeImagePulls: false` in its kubelet configuration installs faster.
- The kserve package fails on a cold single node. The install retry of
  `helmops.go` gives three attempts 20 seconds apart, and the webhook of the
  release needs longer when the image still pulls. A second run of the
  installer passes. Make the retry wait for the webhook Deployment instead of
  a fixed sleep. Between two attempts, the retry also uninstalls a failed
  first release, and that removes the Deployment of the webhook. A sequence
  that passed on a test cluster keeps the failed release: install, then
  `kubectl rollout status deployment/kserve-controller-manager -n
  kserve-system`, then install again as an upgrade.
- The AIM images of the 0.8.5 release do not run on a host whose amdgpu
  driver is older than their ROCm. On `useocpm2m-silogen-014`, driver
  6.19.14 with the ROCm 7.0.2 amdsmi of the image, `amdsmi_get_gpu_activity`
  answers AMDSMI_STATUS_UNEXPECTED_DATA. The GPU detector of the runtime
  holds all three amdsmi calls in one try block, so one failing call hides
  the GPU. It reports `Detected GPU: NONE`, finds no compatible profile and
  the predictor container exits. The `amd-smi` command line of the same
  image reads the GPU without fault, and the aim-base 0.12 image answers the
  same call without fault. Ask the aim-engine team to read the activity of a
  GPU in its own try block. The GPU test uses the 0.11.1 image.
- The CPU accelerator detector of the aim-engine chart has no node affinity,
  although its values comment says it targets nodes without a GPU. On an
  MI300X node it reports `model=CPU count=1` and its startup probe never
  passes, so the DaemonSet stays 0/1. The `default` profile turns it off.
  Ask the aim-engine team for the node affinity.
- The accelerator detector images live in `amdenterpriseai` and the chart
  ships an empty `imagePullSecrets`. The images are public today, so a pull
  Secret only lifts the rate limit of an anonymous pull. A package that
  makes registry Secrets from one place would remove the manual step when a
  registry does need credentials.
- The `absence of components` step of `tests/smoke.sh` holds every Pod of the
  cluster to Running or Succeeded, so a GPU cluster fails the step while any
  Pod of `kube-amd-gpu` is not ready, although steps 1 to 7 pass. Give the
  step a namespace list. The step now runs only in the namespace
  `aims-test`, but `just smoke-gpu` also uses that namespace.
- Node-feature-discovery for the `-cpu` profiles, so that the CPU detector
  of aim-engine can label the node. Today the `-cpu` profiles run no
  detector, because the result would go into a feature file that nothing reads.
- A `default` install on a cluster with no GPU fills the disk. The catalog
  of `default` discovers every Instinct model, and each discovery pod pulls a
  model image of about 10 GiB. On a CPU-only node with a 96 GiB disk the worker
  pulled about 80 GiB in 25 minutes, and the uninstall then timed out in the
  pre-delete hook of `amd-gpu-operator`. The discovery pods must not pull an
  image on a node with no GPU.
- `aim-catalog` does not remove the pods of its discovery Jobs. Ten minutes
  after an install, `aim-system` held 160 `Succeeded` pods. Ask the
  aim-engine team for `ttlSecondsAfterFinished` on the Job.
- The cert-manager pods declare no requests and no limits, so the scheduler
  does not see them.
- Two empty namespaces stay after an uninstall: `aims-test` from
  `--smoke-test` and `aims-system` from the `token-factory` install. Neither is the
  namespace of a package, so the purge does not remove them.
- An uninstall keeps more CRDs than necessary. It keeps a CRD when a package
  that stays ships the same name in its chart, also when nothing that stays
  uses the API group. The CRDs go later with the base profile. Make the
  decision from the live owners, not from the chart names.
- `tests/aimservice-dummy.yaml` stays on the deprecated v1alpha1 AIMService.
  v1alpha2 rejects `spec.template`, so it cannot set `allowUnoptimized`, and
  the profile pipeline has no `model.custom` shortcut. The move needs a
  base-image AIMModel for `aim-dummy`, a derived AIMModel with the
  `tiny-gpt2` source, and an AIMService with `spec.model.name`. `smoke.go`
  then applies three objects.
- Blueprints on top of the default profile.
- An AIRM package. The `token-factory` profile holds AIWB without AIRM.
- Autoscaling as a capability that the cluster gives, `autoscaling.keda`, with
  a probe.
- The EPYC llama-3.2-1b model as a more realistic smoke test, after the CPU
  features of the test VM are known.
- Copy `ghcr.io/silogen/aim-dummy` to `amdenterpriseai`, so that the smoke test
  does not depend on a silogen image. The image is public today.
- One source of truth for the versions of the ArgoCD path and the
  token-factory path.
  Today `tests/check-version-drift.sh` compares them.
- Add `token-factory/` to the release tarball.
- An air-gapped install with vendored charts. This is partly done. The
  `token-factory` binary holds every chart of its release.
  `docs/airgap/hauler.sh --profile` packs the charts and images of one
  profile, and `dehauler.sh` applies them. No one has tested this end to end
  with `token-factory install`.
- A profile override file for the installer, `--values <file>`.
- An upgrade test with two published chart versions.
- Remove `docs/manual_helm_install/aiwb-standalone`. EAI-8674 tracks this.
- Persistent storage for Dex, so that a restart of the Dex Pod does not make
  every login session and every token for `modelAuth: jwt` invalid. The
  `kubernetes` storage of Dex needs cluster-scoped RBAC for its CRDs.
- A branded Dex login page for Token Factory. Today it shows the stock Dex
  page.
- Rename the `keycloak` values block of the aiwb chart to `oidc` in one
  breaking change. Today the `oidc` block derives its defaults from it.
  EAI-5551 is related.
- S3 for Token Factory as one `weed server -s3` Pod without the operator, when a
  profile needs S3 with the smallest footprint.
- Ask the AIWB team for a switch that stops the `OpenTelemetryCollector`
  object. Then the `opentelemetry-crds` package can go away.
- The `AIMClusterRuntimeConfig default` object. Both the aim-engine chart and
  the aiwb chart make it under the same name, so only one release can own it.
  In `token-factory` the aiwb chart owns it, and it sets `pvcHeadroomPercent: 100`
  where the CRD default is 10, so a model volume is about two times the model
  size.
- Ask the AIWB team to make the `minio-credentials` reference optional.
  Today Token Factory makes the Secret with empty values, because a
  `secretKeyRef` is not optional.
- `extends` of more than one level, and removal of a base package, when a
  third profile needs them.
- Ask the aim-engine team for a value that stops the controller from watching
  Gateway and HTTPRoute. Then the `gateway-api-crds` package can go away.
- Ask the aim-engine team for a cache access mode that follows
  `caching.mode: Dedicated`. Today every cache claim is ReadWriteMany, so a
  cluster with ReadWriteOnce storage needs Kyverno.
- Merge the CRD packages back into their parent packages if helm learns to
  build a release manifest after the CRDs of the same release apply.

## Done

- The release pipeline builds the `token-factory` binary for linux/amd64,
  linux/arm64 and darwin/arm64 and attaches it to each release, see
  [Download](../README.md#download). The release tarball does not hold
  `token-factory/`, because the binary contains the charts and profiles.

- The demo sets `openBao.enabled: false` of aiwb-chart 2.0.4-rc.1 and makes
  no `aiwb-openbao-token` Secret. The Go probe of `secrets.demo` looked for
  `cluster-auth-admin-token`, a Secret that nothing makes, so it never passed
  and a profile without the `aiwb-demo-secrets` package failed validation.
  A test now holds the probe to the Secrets that the package renders.
- The model routes of the demo ask for a Dex token, see
  [ADR 0007](adr/0007-dex-token-on-the-model-routes-of-the-demo.md).
  Before this change, the routes on `workloads.<domain>` answered without a
  token. `just show-token-demo` prints a token that is valid for 7 days, and
  a curl example. Tested on a GPU node on 2026-09-28: 401 without a token or
  with a wrong token, 200 with a token, and `just smoke-ui` passes.
- The model routes of the `token-factory` profiles ask for an Envoy API key,
  see [ADR 0009](adr/0009-api-key-on-the-model-routes.md). `modelAuth: jwt`
  keeps the Dex token of ADR 0007. `just api-key add <client>` makes a key
  and prints a curl example, `just api-key revoke <client>` removes it.
- Pod traffic between the nodes of a k0s cluster on OCI. An OCI VNIC drops a
  packet whose source address is a pod address, so kube-router must run in
  full overlay mode. On a k0s cluster whose kube-router does not, edit the
  kube-router manifest on the control-plane node. k0s applies the edit within
  a minute:

  ```bash
  sudo sed -i 's|- "--run-router=true"|- "--run-router=true"\n        - "--overlay-type=full"\n        - "--enable-overlay=true"|' \
    /var/lib/k0s/manifests/kuberouter/kube-router.yaml
  ```
