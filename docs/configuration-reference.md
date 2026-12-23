# Configuration reference

Cluster Forge configuration variables: root Argo CD `helmParameters`, selected
root `global` keys, install scripts, and platform gate helpers.

## Root chart Argo CD helmParameters

| Application | Parameter | Default (root) | Purpose |
|-------------|-----------|----------------|---------|
| `aim-engine` | `clusterRuntimeConfig.enable` | `'false'` | Quoted string so Argo CD / Helm pass a boolean-looking value without YAML converting it to a boolean. When `'false'`, the aim-engine chart does not render `AIMClusterRuntimeConfig`. Set `'true'` for OpenShift/manual installs that need aim-engine-managed routing (see `docs/openshift/install.sh` and `docs/manual_helm_install/aiwb-standalone/scripts/install_base.sh`). |
| `aim-engine` | `manager.image.repository` | `amdenterpriseai/aim-engine` | aim-engine controller image repository (tag comes from the chart / `repoVersion`). |
| `aim-engine` | `manager.artifactDownloaderImage` | `docker.io/amdenterpriseai/aim-artifact-downloader:v0.2.8` | Full image reference for the artifact-downloader sidecar. The tag includes the `v` prefix. |
| `aim-engine` | `acceleratorDetector.cpu.image.tag` | `"0.13"` | `aim-epyc-base` tag for the CPU accelerator detector. The chart default `0.11` labels EPYC nodes `aim-accelerator.CPU` instead of the EPYC model (for example `EPYC_ZEN4`), so no EPYC profile matches. |
| `ai-gateway-discovery` | `controller.bodyAuthMaxRequestBytes` | `4194304` (from `global.aiGateway.bodyAuthMaxRequestBytes`) | Per-model catch-all SecurityPolicy body-authz ceiling. Must match `envoy-gateway-config`'s `aiGateway.bodyAuthMaxRequestBytes`. |
| `envoy-gateway-config` | `aiGateway.bodyAuthMaxRequestBytes` | `4194304` (from `global.aiGateway.bodyAuthMaxRequestBytes`) | Gateway-scoped `ai-gateway-default-deny` `bodyToExtAuth.maxRequestBytes`. See [AI Gateway body-authz request size](#ai-gateway-body-authz-request-size). |

Defined in `root/values.yaml` under `apps.<app>.helmParameters`.

## AIRM image repository

Leave `AIRM_IMAGE_REPOSITORY` unset for the standard cluster-bloom install.
When set, the Gitea init job replaces the entire `apps.airm.helmParameters`
list. It sets repositories for the API, UI and dispatcher, but `airm-agent`
still uses `docker.io/amdenterpriseai/airm-agent:2.2.0`.

The replacement also omits the root `projectGrants` overrides. The AIRM
2.2.0 chart then grants access to `ai-gateway-discovery-sa` in
`envoy-ai-gateway-system`. Cluster Forge runs that service account in
`ai-gateway-system`.

For a private registry, start with the complete `apps.airm.helmParameters`
list from `root/values.yaml` in the `cluster-values` overlay. Add the image
overrides, including `airm-agent.airm.image.repository` and, if required,
`airm-agent.airm.imagePullSecrets[0].name`. Before sync, check the rendered
images, pull secrets and project grants for AIWB and AI Gateway Discovery.

## Image tags and reproducibility

The release selects chart versions. Some images use mutable tags:

- Gitea and OpenBao jobs use `ghcr.io/silogen/cluster-tool:latest`.
- Gitea and OpenTelemetry Operator Helm tests use `docker.io/library/busybox:latest`.
- The GPU device plugin and node labeller use `docker.io/rocm/k8s-device-plugin`
  with tags `latest` and `labeller-latest`, respectively.

Record the resolved image digests to reproduce a deployment. The
[AIM catalog](aim_catalog_lifecycle.md#version-policy) also contains
release candidate tags.

## AI Gateway body-authz request size

`global.aiGateway.bodyAuthMaxRequestBytes` (default `4194304`, 4MiB) is the
shared ceiling for the body-aware extAuth filter on the header-less
(model-in-body) path. A body over this value returns HTTP 413 and skips
authorization (this precedence holds even over `failOpen`). Tune it per
environment in the cluster-values overlay; keep it a positive integer (Helm
renders it through `int64` so a float/scientific-notation value does not
publish `maxRequestBytes: 0`).

`root/values.yaml` wires the same value into both
`controller.bodyAuthMaxRequestBytes` (ai-gateway-discovery) and
`aiGateway.bodyAuthMaxRequestBytes` (envoy-gateway-config). Discovery's
rule-scoped policies override the gateway-scoped one per route, so the two
must stay in step. The chart-local default in
`sources/envoy-gateway-config/values.yaml` is the same number and applies
only if the root helmParameter is omitted.

## Envoy apps gateway load balancer

The apps gateway Service is a LoadBalancer. A cloud load balancer controller
often needs Service annotations. Some controllers, such as OpenStack CCM,
still read `spec.loadBalancerIP`.

Envoy Gateway 1.8.1 copies `envoyService.annotations` and
`envoyService.loadBalancerIP` onto that Service. Set the chart values below
from the cluster-values overlay, under
`apps.envoy-gateway-config.valuesObject.appsGateway`.

| Value | Default | Purpose |
|-------|---------|---------|
| `serviceAnnotations` | `{}` | Annotations Envoy Gateway copies onto the apps gateway Service. |
| `loadBalancerIP` | `""` | Fixed load balancer IP. Envoy Gateway writes `spec.loadBalancerIP`. |

An empty value leaves the Service field unset. `externalIP` still writes the
`externalIPs` patch for a cluster that has no load balancer. The two settings
can both be set: they write different Service fields.

## `seaweedfs-config` integrations

| Value | Default | Purpose |
|-------|---------|---------|
| `externalSecrets.enabled` | `true` | Get the S3 and admin credentials from OpenBao through external-secrets. If `false`, the chart makes the two Secrets itself and keeps their values on upgrade. |
| `httpRoute.enabled` | `true` | Make the Gateway API HTTPRoutes for the S3 API and the admin UI. |

The Spur `seaweedfs` package sets both values to `false`, because the minimal
core has no OpenBao, no external-secrets and no gateway.

## `gpuaas` (optional GPUaaS vNode API)

The `gpuaas` app is in no `enabledApps` list. To install it, add `gpuaas` to
the full `enabledApps` list in your cluster-values overlay. Then create users
with the `gpuaas-users` script from the service repository. The service refuses
every request until the `gpuaas-users` Secret has a user.

| Value | Default | Purpose |
|-------|---------|---------|
| `image.repository` | `ghcr.io/silogen/gpuaas` | Service image. This is a placeholder until the registry is agreed. |
| `image.tag` | `0.1.0` | Service image tag. Pin a digest for a release. |
| `usersSecret` | `gpuaas-users` | Secret that maps each user name to the sha256 digest of the user's token. The chart does not make it. |
| `reconcileInterval` | `5s` | Time between two reconcile passes. |
| `backend` | `simulator` | `simulator` makes simulated hosts and vNodes and marks every response as demo. `kubevirt` makes a KubeVirt VirtualMachine for each vNode. |
| `sizes` | `gpu-1x`, `gpu-8x` | The vNode sizes. The CPU, memory and disk values are test values until the target sizing is agreed. |
| `simulator.hosts` | 2 hosts with 8 MI300X | The simulated GPU hosts. |
| `simulator.delay` | `5s` | Time from order to `running` for a simulated vNode. |
| `kubevirt.hostLabel` | `gpuaas.silogen.ai/host=true` | Label selector for the nodes that are GPU hosts. |
| `kubevirt.gpusPerHost` | `8` | GPUs for each host when `kubevirt.gpuDeviceName` is empty. |
| `kubevirt.gpuDeviceName` | `""` | Permitted host device name for GPU passthrough. If empty, the VMs get no GPUs (CPU test mode). |
| `kubevirt.image` | `quay.io/containerdisks/ubuntu@sha256:ea164c514b308286bdc179b403298efd2d8ae549af518a82a029e1bbb027f3a4` | Guest containerDisk image: Ubuntu 24.04, pinned by digest. |
| `kubevirt.sshUser` | `ubuntu` | Guest user that gets the SSH key from the order. |
| `httpRoute.enabled` | `false` | Make an HTTPRoute for `gpuaas.<domain>` on the `https` Gateway. `root/values.yaml` sets it to `true`. |

The `kubevirt` backend needs KubeVirt in the cluster. It also adds a
ClusterRole that can read nodes. The `simulator` backend needs namespace rights
only.

## AI Gateway webhook TLS (prevention vs heal)

Mainline clusters issue the envoy-ai-gateway mutating webhook serving cert via
cert-manager (`controller.mutatingWebhook.certManager.enable: true` in
`root/values.yaml`). ca-injector keeps `clientConfig.caBundle` aligned with the
issued Certificate.

The heal script below is for legacy genCA clusters, post-cutover recovery, and
operator runbooks when drift still occurs (EAI-8292).

## `scripts/ai-gateway-webhook-health.sh`

Probe and heal the envoy-ai-gateway pod mutating webhook. Defaults match the
`envoy-ai-gateway` chart.

| Variable | Default | Purpose |
|----------|---------|---------|
| `WEBHOOK_NAME` | `envoy-ai-gateway-gateway-pod-mutator.envoy-ai-gateway-system` | `MutatingWebhookConfiguration` resource name |
| `SECRET_NAMESPACE` | `envoy-ai-gateway-system` | Namespace of the webhook TLS secret |
| `SECRET_NAME` | `self-signed-cert-for-mutating-webhook` | Secret containing `ca.crt` |
| `CONTROLLER_NAMESPACE` | `envoy-ai-gateway-system` | AI Gateway controller namespace |
| `CONTROLLER_DEPLOYMENT` | `ai-gateway-controller` | Deployment restarted during heal |
| `GATEWAY_NAMESPACE` | `envoy-gateway-system` | Namespace for probe pods and Envoy data-plane restarts |
| `APPS_GATEWAY_NAME` | `https` | Apps Gateway checked after heal |
| `AI_GATEWAY_NAME` | `ai-gateway` | AI Gateway checked after heal (skipped when absent) |

Flags: `--probe-only` (no heal). Healing always restarts https and ai-gateway Envoy
data-plane Deployments and verifies Gateway `Programmed=True` before exit 0.

## `scripts/platform-gates/`

Post-handoff cluster checks. See [`scripts/platform-gates/README.md`](../scripts/platform-gates/README.md).

| Variable | Default | Purpose |
|----------|---------|---------|
| `PLATFORM_DOMAIN` | *(required)* | Cluster apex domain for HTTPS gate |
| `CLUSTERFORGE_RELEASE` | `unknown` in report | Recorded in gate report metadata only |
| `PLATFORM_GATES_HOST` | `hostname -f` | Hostname recorded in report metadata |
| `PLATFORM_GATES_REPORT` | `~/platform-gates-report.txt` | Output path for `run-all.sh` |
| `PLATFORM_GATES_BLOOM_LOG` | `~/bloom-cli.log` | Bloom log tail on gate failure |
| `PLATFORM_GATES_BLOOM_LOG_TAIL` | `50` | Lines of bloom log included on failure |
| `PLATFORM_GATES_CURL_TIMEOUT` | `30` | Seconds for `https-aiwb-ui.sh` curl |
| `GATEWAY_NAMESPACE` | `envoy-gateway-system` | Namespace for gateway programmed gate |
| `APPS_GATEWAY_NAME` | `https` | Apps Gateway name |
| `AI_GATEWAY_NAME` | `ai-gateway` | AI Gateway name (skipped when absent) |

Webhook gate env vars are inherited from `ai-gateway-webhook-health.sh`.

## `spur/spur-aims` (the Spur CLI plugin)

Installs a Spur profile on a Spur Kubernetes cluster, as the Spur CLI plugin
`spur aims`. Every chart of the release is inside the binary, so it takes
no ref and needs no tool on the node. See
[`spur/spur-aims/README.md`](../spur/spur-aims/README.md).

| Flag or variable | Command | Default | Meaning |
|---|---|---|---|
| `<profile>` | `install`, `validate` | `default` | The profile name. A blank name is `default`, the profile on AMD Instinct GPUs. |
| `<profile>` | `uninstall` | every recorded profile | A blank name removes every recorded profile, a child before its base. |
| `--var name=value` | `install`, `validate` | none | Fill a variable that the profile declares. Repeat per variable. |
| `--kubeconfig <path>` | all but `list` | none | Use this kubeconfig instead of asking Spur for one. |
| `--pull-secret <file>` | `install` | none | Docker config JSON for the Secret `aim-pull` in `aim-system`. |
| `--no-gpu` | `install`, `validate` | off | Add `-cpu` to the profile name: `default-cpu` or `demo-cpu`, with no GPU operator. Refused when the name already ends with `-cpu`. |
| `--smoke-test` | `install` | off | Deploy the dummy model after the install and wait until it is ready. |
| `--keep-data` | `uninstall` | off | Keep the PVCs and the CRDs of the profile. |
| `--yes` | `uninstall` | off | Remove without the `Remove? [y/N]` question. Needed when stdin is not a terminal. |
| `KUBECONFIG` | all but `list` | none | Used when `--kubeconfig` is not given. |
| `PULL_SECRET_JSON` | `install` | empty | Same content as `--pull-secret`, as a string. |
| `SPUR_BIN` | `install`, `validate`, `status`, and every command that needs a kubeconfig | `spur` | The Spur binary to ask for a kubeconfig and for the node GRES. |
| `ref` (build time) | `just build <ref>` | the current branch | The version string that `version` prints and the install record keeps. |

## `spur/tests/smoke.sh`

| Variable | Default | Meaning |
|---|---|---|
| `PULL_SECRET_JSON` | empty | Docker config JSON for the registry of the test image. The dummy image is public, so it is optional. The GPU test image needs the Docker Hub credentials. |
| `HF_TOKEN` | empty | Hugging Face token for a gated model. The test puts it in the Secret `hf-token` in the test namespace. The dummy model does not need it. |
| `AIM_TIMEOUT` | `15m` | How long to wait for the AIMService conditions. |
| `KEEP` | `0` | `1` keeps the `aims-test` namespace after the test. |

## `spur/footprint/footprint.sh`

| Variable | Default | Meaning |
|---|---|---|
| `NAMESPACES` | `kyverno cert-manager kserve-system aim-system` | Namespaces to measure. |

## `docs/manual_helm_install/full-platform/scripts/`

These variables tune the manual Helm installation of the full platform
(AIRM and AIWB). `docs/manual_helm_install/full-platform/INSTALL.md` gives the
procedure that uses them. Each one is an environment variable that you export
before you run a script.

| Variable | Default | Meaning |
|---|---|---|
| `DOMAIN` | none, required | The DNS domain. The gateway serves `https://*.<domain>`. |
| `STORAGE_CLASS` | none, required | The StorageClass that each PersistentVolumeClaim uses. |
| `AIWB_CNPG_INSTANCES` | empty | Number of AIWB PostgreSQL instances. Empty uses the chart default, 3. Set `1` on a cluster with one node. |
| `TLS_CERT` | empty | Path to a certificate chain in PEM form. Empty makes a self-signed certificate. |
| `TLS_KEY` | empty | Path to the private key of `TLS_CERT`. |
| `SECRETS_FILE` | `scripts/.secrets.env` | Path of the generated password file. |
| `CLUSTER_FORGE_DIR` | `scripts/.cluster-forge` | Path to a Cluster Forge checkout. Set it to this repository, and the scripts clone nothing. |
| `CLUSTER_FORGE_REF` | `main` | The git reference to clone when `CLUSTER_FORGE_DIR` is not set. |
| `CHART_VERSION` | `2.0.3` | Version of the AIRM and AIWB infrastructure charts for PostgreSQL, RabbitMQ and External Secrets. The application commands and AIM Engine scripts specify their own versions. |
| `CLUSTER_NAME` | `demo-cluster` | The cluster name that the GPU metrics carry. |
| `DRIVER_VERSION` | `7.0` | DeviceConfig driver train. Instinct default is `7.0`. Radeon uses `7.13`. This is not the host `amdgpu` package version. |
| `RWX_MUTATION` | `auto` | Apply the Kyverno policy that rewrites a ReadWriteMany claim to ReadWriteOnce. `auto` applies it for `rancher.io/local-path` only. `on` and `off` force the choice. |
| `GPU_READY_TIMEOUT_SECONDS` | `600` | How long to wait for a node to advertise `amd.com/gpu`. |
| `KSERVE_ATTEMPTS` | `3` | How many times to install KServe. Its webhook is not ready on the first attempt. |
| `ENVOY_GATEWAY_ATTEMPTS` | `4` | How many times to install the Envoy Gateway. |
| `KUBECTL_TIMEOUT` | `180s` | Timeout for each delete in `uninstall.sh`. |
| `AIM_HARDWARE_FAMILY` | empty | Comma-separated [catalog profiles](../sources/aim-cluster-model-source/README.md#hardwarefamilies): `epyc`, `instinct` and `radeon`. Empty installs the unfiltered catalog. The `cpu` placeholder installs no sources. |
| `AIM_CATALOG_TIMEOUT_SECONDS` | `900` | How long to wait for the first AIMClusterModel to become Ready. |
