# Token Factory

This path installs a minimal cluster-forge on a Kubernetes cluster that
already exists. The `token-factory` installer does the install: one Helm
release per package, with the Helm library, from the charts inside the binary.
It does not install ArgoCD, Gitea or OpenBao.

There are four profiles:

- `default` gives one model endpoint that aim-engine and KServe serve on AMD
  Instinct GPUs. It holds the AMD GPU operator, turns the accelerator detector
  on and takes the Instinct family of the catalog. It does not install AIRM,
  AIWB, Dex, Kaiwo, Kueue, a gateway or a UI.
- `default-cpu` gives the same on a cluster with no GPU: no GPU operator, no
  accelerator detector, and the EPYC family of the catalog.
- `token-factory` extends `default` with a gateway, one PostgreSQL Pod, Dex as
  the OIDC issuer and AIWB. A model call needs an API key. See
  [The token-factory profile](#the-token-factory-profile).
- `token-factory-cpu` is the same on top of `default-cpu`. It is a test aid
  for a node with no GPU.

A blank profile name is `default`. `--no-gpu` adds `-cpu` to the name. The
profile `test-s3` exists for one test only, see [Test](#test).

This path runs beside the ArgoCD path in `root/`. It does not replace it.
The same profiles can also go to the Argo CD of a site as generated
Applications, see [Argo CD output](#argo-cd-output).

## Prerequisites

- A Kubernetes cluster and a cluster-admin kubeconfig.
- A default StorageClass with dynamic provisioning.
- No tool on the node. The build of the binary needs `just`, `go` and, once,
  `helm` with the network. The test scripts need `kubectl`, `helm`, `yq` v4
  and `jq`.
- On k0s, set `amd-gpu-operator-config.podResourceAPISocketPath:
  /var/lib/k0s/kubelet/pod-resources` in the `values` of the
  `amd-gpu-operator-config` entry of the profile, then build the binary. The
  profiles are inside the binary and use the default kubelet path. On k0s the
  GPU metrics exporter does not start with that path.

The `just` commands in this document run in the `token-factory` directory.
From the root of the repository, use `just token-factory/<command>`.
`just --list` shows every command.

### Storage and routing

aim-engine 0.2.6 asks for ReadWriteMany cache volumes. If your default
StorageClass gives ReadWriteOnce only, as local-path-provisioner does, keep the
`kyverno` and `kyverno-policies-storage-local-path` packages in the profile.
They rewrite the access mode at admission time. Take them out when the cluster
gives ReadWriteMany.

The `default` profiles do no routing. Use a port-forward to reach the model.
They add no autoscaling. If a profile needs autoscaling, the cluster must give
it.

## Download

Each cluster-forge release has the binary as a release asset. The asset name
is `token-factory-<os>-<arch>`, for `linux-amd64`, `linux-arm64` and
`darwin-arm64`. The asset `token-factory-sha256sum.txt` holds the checksums.

```bash
TAG=<release tag>
gh release download "$TAG" --repo silogen/cluster-forge \
  --pattern 'token-factory-linux-amd64' --pattern 'token-factory-sha256sum.txt'
sha256sum --check --ignore-missing token-factory-sha256sum.txt
sudo install -m 0755 token-factory-linux-amd64 /usr/local/bin/token-factory
token-factory version    # prints the release tag
```

The binary alone can install and remove a profile. To make an API key, you
need a checkout of cluster-forge for `token-factory/scripts/api-key.sh`, and
`kubectl` and `jq`, see
[Call a model from outside the cluster](#call-a-model-from-outside-the-cluster).

## Install

With a downloaded binary, you need no checkout and no `just`. Run
`token-factory install` directly, see [The installer](#the-installer).

From a checkout, build the binary once, see
[installer/README.md](installer/README.md):

```bash
# See installer/README.md for troubleshooting if errors are encountered
just all
```

Then, on any cluster:

```bash
export KUBECONFIG=/path/to/admin.kubeconfig
just install            # default, on AMD Instinct GPUs
just install --no-gpu   # default-cpu
```

`just install` runs `installer/token-factory install`. See
[The installer](#the-installer) for every command.

## Install on empty nodes

Token Factory does not need cluster-bloom. On nodes with no Kubernetes,
cluster-bloom is the reference tool that makes the cluster.
[examples/bloom.yaml](examples/bloom.yaml) is the cluster-bloom configuration
for one GPU node. It sets `CLUSTERFORGE_RELEASE: none`, so cluster-bloom
installs no Argo CD, no Gitea, no OpenBao and no cluster-forge root app.

cluster-bloom with this file gives:

- The amdgpu DKMS driver and AMD-SMI on the host.
- RKE2 with Cilium, with no ingress controller, so port 443 is free.
- The default StorageClass `default` from local-path-provisioner. The volumes
  go to `/opt/local-path-provisioner`, or to the disks in `CLUSTER_DISKS`.
- The Secret `cluster-tls` in `envoy-gateway-system`, with a self-signed
  certificate for `*.<DOMAIN>`, or with your certificate when you set
  `CERT_OPTION: existing`, `TLS_CERT` and `TLS_KEY`.

It does not give a load balancer. cluster-bloom writes a MetalLB address pool,
but MetalLB itself comes with cluster-forge. Thus give the node address to the
gateway, as below.

Prerequisites that stay with you:

- An Ubuntu version that cluster-bloom supports, and root access.
- On Ubuntu 26.04, no kernel upgrade before the install. With kernel
  7.0.0-1017-oracle, AppArmor refuses signals between the processes of a
  container, and postgres hangs at start. The kernel 7.0.0-1009-oracle of the
  OCI image works. containerd v2.3.8 corrects its AppArmor profile, and on
  2026-12-09 no RKE2 release had that version.
- 100 GB or more for `/var/lib/rancher`. cluster-bloom stops below 100 GB and
  recommends 500 GB.
- A DNS name for `*.<domain>` that points to the node, or a `nip.io` name.
- Pull access to the image registries.
- The `bloom` binary of a cluster-bloom release and the `token-factory`
  binary, see [The installer](#the-installer).

Set `DOMAIN` in a copy of `examples/bloom.yaml`, then run on the node:

```bash
sudo bloom cli bloom.yaml
export KUBECONFIG=$HOME/.kube/config
token-factory install token-factory --var domain=<domain> \
  --var gatewayServiceType=ClusterIP --var gatewayExternalIP=<node-ip>
```

Use the same name for `DOMAIN` and `domain`. cluster-bloom writes the admin
kubeconfig of RKE2 to `/etc/rancher/rke2/rke2.yaml`, and copies it to
`~/.kube/config` of root and of the user who ran `sudo`. The installer reads
only `--kubeconfig` and `KUBECONFIG`, so set one of them. To run the
installer on another machine, copy `~/.kube/config` from the node. Its server
address is the node address.

On a cloud VM behind NAT, for example on OCI, the node interface has only the
private address, and the packets arrive at that address. Give the private
address as `gatewayExternalIP`, and use the public address in a `nip.io`
domain. A company TLS proxy, for example Zscaler, can refuse the self-signed
certificate. To test from behind such a proxy, set `CERT_OPTION: existing`
with a trusted certificate, or call from a client outside the proxy.

With `token-factory install`, the package `selfsigned-tls` makes no
certificate when a `cluster-tls` Secret that it did not issue already exists.
Thus the certificate of cluster-bloom stays. With the Argo CD output, take the
package `selfsigned-tls` out or replace it, because there it overwrites the
Secret. The certificate that `CERT_OPTION: generate` makes is valid for 365
days, and cluster-bloom does not renew it. `uninstall` deletes the namespace `envoy-gateway-system`
and the Secret with it.

## The token-factory profile

The profile gives the whole path: log in through Dex, deploy a model from the
catalog with the AIWB UI, chat with the model, and call it with an API key. AIWB runs in standalone
mode, so it needs no AIRM and no Kueue.

```bash
export KUBECONFIG=/path/to/admin.kubeconfig
just install token-factory --var domain=tf.example.com
```

On a cluster without a load balancer, give the node address to the gateway and
use a `nip.io` name. On a cluster with no GPU, add `--no-gpu`:

```bash
just install token-factory --no-gpu \
  --var domain=10.0.255.181.nip.io \
  --var gatewayServiceType=ClusterIP \
  --var gatewayExternalIP=10.0.255.181
```

The profile declares three variables:

| Variable | Meaning |
|---|---|
| `domain` | The DNS name under which the cluster answers. Required. Use a `nip.io` name such as `203.0.113.10.nip.io` when there is no real DNS name. |
| `gatewayServiceType` | Service type of the Envoy data plane. Default `LoadBalancer`. |
| `gatewayExternalIP` | Node address that a `ClusterIP` Service also answers on. A comma-separated list gives more than one address. Optional. |

The install prints the URLs and the login of the Dex user at the end.

### The login

Dex is the OIDC issuer of the profile: one Pod, one static user
`devuser@<domain>`, one client `aiwb`, and its state in memory, so a restart
of the Pod ends every session. The `aiwb-demo-secrets` package makes the
password and the client secret. AIWB can log in through any OIDC issuer. The
`oidc` block of the aiwb chart sets the issuer, the internal URL, the client
and the JWKS URL. To use your own issuer, replace the `dex` package and set
that block in the profile.

### Call a model from outside the cluster

AIM makes a route for each model on `workloads.<domain>`. The aiwb chart puts
no access control on these routes, so the aiwb package adds a `SecurityPolicy`
of Envoy Gateway that asks for an API key on each of them. A request without a
key or with a wrong key gets 401. The UI chat calls the model inside the
cluster, so it does not need a key.

The keys are in the Secret `model-api-keys` in the namespace of the models,
`workbench`. Each entry of the Secret is one client name and its key. Helm and
Argo CD do not manage this Secret, so an upgrade does not change the keys.
The Secret does not exist until the first `add`. Until then, Envoy Gateway
refuses each model call with HTTP 500 and not 401, and the `SecurityPolicy`
has the condition `Accepted=False`.
The policy covers the model routes in the namespace `workbench` only.

Make a key for a new client. The script adds an entry to the Secret, and
makes the Secret if it does not exist. It prints the key and a curl example:

```bash
just api-key add alice
```

Call the model. The client sends the key in the `Authorization` header, as an
OpenAI client does. Envoy removes the prefix `Bearer ` before it compares the
key. The prefix is case-sensitive: `bearer ` fails. A key with no prefix also
works. Envoy removes the `Authorization` header before it sends the request to
the model, so the model does not get the key. Use `-k`, because the default
certificate is self-signed:

```bash
export API_KEY=<key of alice>
curl -sk -H "Authorization: Bearer $API_KEY" \
  https://workloads.<domain>/<namespace>/<workload-id>/v1/models
curl -sk -H "Authorization: Bearer $API_KEY" -H 'Content-Type: application/json' \
  https://workloads.<domain>/<namespace>/<workload-id>/v1/chat/completions \
  -d '{"model":"<model>","messages":[{"role":"user","content":"hi"}]}'
```

Revoke the key of a client. The script removes the entry from the Secret:

```bash
just api-key revoke alice
```

To replace the key of a client with no time without a key, add a key with a
second client name, for example `alice-2`. Give the new key to the client.
Then revoke `alice`.

Envoy read a change of the Secret in less than one second on a one-node test
cluster. Each key can call each model. For keys for each model, use the full
cluster-forge installation.

To use a token of the OIDC issuer in place of the API key, set
`modelAuth: jwt` in the values of the aiwb package. The value `modelAuth`
takes `apiKey` (the default) or `jwt`, so only one policy is on a route.

### How traffic reaches the gateway

- **A cloud load balancer or MetalLB.** Keep the default
  `gatewayServiceType=LoadBalancer`. Point `*.<domain>` at the address of the
  Service.
- **No load balancer.** Use `--var gatewayServiceType=ClusterIP --var
  gatewayExternalIP=<node-ip>`. The Service keeps the node address in
  `externalIPs`, so the node answers on port 443.
- **A cloud VM behind NAT**, for example on OCI. The packets arrive at the
  private address, and a pod cannot reach the public address of its own
  node. Give both addresses, private first:
  `--var gatewayExternalIP=<private-ip>,<public-ip>`. Then the pods and the
  node reach `auth.<domain>` and the other names of the public address
  through the Service.
- **Neither works.** Use `--var gatewayServiceType=NodePort` and the port that
  the Service gets.

The Envoy gateway of the `token-factory` profiles uses port 443 on the node. An ingress
controller of the cluster that already holds port 443, for example Traefik or
ingress-nginx, collides with it. Disable that ingress controller, or use
`gatewayServiceType=NodePort`.

### What the profile does not do

- The API-key page of AIWB is hidden and its endpoints answer 503. There is
  no OpenBao and no ai-gateway-discovery. The model routes ask for an Envoy
  API key instead, see [Call a model from outside the cluster](#call-a-model-from-outside-the-cluster).
- Datasets, artifacts and models that need S3 answer "storage unavailable".
  There is no S3 in the profile. The `seaweedfs-operator` and `seaweedfs`
  packages are in the profile as comments.
- The metrics panels stay empty. There is no Prometheus.
- The browser shows a certificate warning, because the `selfsigned-tls`
  package makes a self-signed certificate. Make your own `cluster-tls` Secret
  in `envoy-gateway-system` before `token-factory install` to remove the
  warning. The package then makes no certificate. With the Argo CD output,
  take the package out or replace it.
- PostgreSQL is one Pod with one volume. There is no backup and no high
  availability.
- A model volume is about two times the model size, because the AIWB chart
  sets `pvcHeadroomPercent: 100`.

### The Secrets

The `aiwb-demo-secrets` package makes every Secret that AIWB, Dex and
PostgreSQL read. It makes each password once and reads it back with `lookup`
on the next run, so an upgrade does not rotate it. `lookup` gives nothing
under `helm template` and under Argo CD, so the package works with the
installer only. The Argo CD output leaves it out, see
[Argo CD output](#argo-cd-output).

This is the package to replace with your own secret management. The
`secrets.demo` capability probe looks for the Secrets themselves, so when they
already exist the package can leave the profile.

## The installer

The `token-factory` binary contains every chart, profile and capability probe
of its release, so the machine that runs it needs no tool and no access to
GitHub. Download it from a release (see [Download](#download)), or build it
with `just all` (see `installer/README.md`). Copy the binary to a machine
that reaches the cluster:

```bash
export KUBECONFIG=/path/to/admin.kubeconfig
token-factory install
token-factory install token-factory --var domain=<node-ip>.nip.io \
  --var gatewayServiceType=ClusterIP --var gatewayExternalIP=<node-ip>
```

| Command | What it does |
|---|---|
| `token-factory list` | The profiles of this installer release. |
| `token-factory install [<profile>]` | Install the profile, `default` when the name is blank. `--var name=value` per profile variable. `--no-gpu` adds `-cpu` to the name. `--smoke-test` deploys a test model after the install. `--pull-secret <file>` makes the image pull Secret from a docker config JSON. `--only <package>` installs one package of the profile. |
| `token-factory validate [<profile>]` | The capability check of `install`, with nothing installed. Takes the same name rules and variables. |
| `token-factory argocd [<profile>]` | Print one parent Argo CD Application of the profile. See [Argo CD output](#argo-cd-output). |
| `token-factory status` | The install record and the live capability probes. |
| `token-factory uninstall [<profile>]` | Show what goes, ask, then remove the packages of the profile. A blank name is every recorded profile. `--yes` skips the question, `--keep-data` skips the namespace purge and the CRD delete, see [Remove](#remove). |
| `token-factory version` | The ref that the binary was built from. |

There is no `upgrade`. An upgrade is an `install` from a newer build.

The installer does not fill in a profile variable. `install token-factory` without
`--var domain=` stops with an error. On a cluster that has no load balancer,
give all three variables as in the example above.

The installer never selects a profile on its own. The GPU profile supports
AMD Instinct GPUs only. On a cluster with no GPU, or on a node with another
AMD GPU, use the `-cpu` profile.

Every install writes the profile, the ref, the time and the variables into the
ConfigMap `install-record` in the namespace `aims-system`. `uninstall`
reads it. When another recorded profile also contains a package, the package
stays on the cluster. So `uninstall token-factory` on a cluster that also has `default`
keeps the base packages.

The installer needs a cluster-admin kubeconfig. `--kubeconfig <path>` gives
it, and without that option the installer uses `KUBECONFIG`.

## Validate

```bash
token-factory validate                     # default
token-factory validate --no-gpu            # default-cpu
token-factory validate token-factory --var domain=tf.example.com
```

`validate` needs the same `--var` values as `install`, so a missing variable
shows before anything installs.

Validation runs before every install. For each `requires` entry of a package,
a package earlier in the profile or a cluster probe of `capabilities.yaml` must
give the capability. The installer stops at the first miss and names the
capability and the packages that give it.

## Remove

```bash
token-factory uninstall token-factory               # shows the plan, asks, keeps the CRDs of default
token-factory uninstall token-factory --keep-data   # no namespace purge, no CRD delete
token-factory uninstall --yes                       # every recorded profile, no question
```

`uninstall` removes the packages of the profile in reverse install order. It
reads the install record. When another recorded profile also contains a
package, the package and every CRD that it ships stay on the cluster. Before
the first removal it prints, for every profile of the run, what goes, what
stays, what is not installed, and the namespaces that the purge deletes with
their PVCs. Then it asks `Remove? [y/N]`. `--yes` skips the question. When
stdin is not a terminal and `--yes` is absent, the command refuses.
When a delete fails, `uninstall` continues with the next item and shows all
errors at the end. It keeps the namespace of a package that it could not
remove. The install record keeps the profile, so a second `uninstall` tries
again the releases and the namespaces that are still there. A CRD stays when
its delete failed after its release went, or when the Helm uninstall of its
release stopped at the wait timeout. Helm deletes the release record also
after a timeout, so a second `uninstall` does not find the package again.
Delete such a CRD with `kubectl`.

`--keep-data` stops the namespace purge and the CRD delete of the installer.
It does not keep what a Helm release holds. The releases `aiwb-demo-secrets`
and `aiwb` hold the namespaces `dex`, `postgres` and `workbench`, so Helm
deletes them with their PVCs, the database and the generated passwords. Helm
also deletes the CRDs in the templates of a chart, for example those of
`aim-engine-crds`, `kserve-crds` and `kyverno`. A new install then starts with
an empty database and new passwords. The plan does not show these namespaces.

A blank name removes every recorded profile, a profile that extends another
recorded profile before its base.

`uninstall` refuses to remove a package that another installed package needs.
An install run never removes anything. A package that you take out of the
profile stays installed until you call `uninstall`. The installer removes
profiles, not single packages. To add and remove an optional package, put it
in a profile that extends the installed one, as `test-s3` does. Then uninstall
that profile.

`uninstall` does not remove the Kubernetes cluster. To remove the installer,
delete the `token-factory` binary.

## Upgrade

Run `install` again with the same profile. The command is idempotent.

The profiles `demo` and `demo-cpu` are now `token-factory` and
`token-factory-cpu`. The install record of a cluster that an earlier binary
installed keeps the old name, and the new binary cannot upgrade or remove that
profile. `uninstall token-factory-cpu` then removes nothing and exits 0. Rename
the record entry once, before the first `install` or `uninstall` with the new
binary:

```bash
kubectl -n aims-system get configmap install-record -o json \
  | jq '.data["token-factory-cpu"] = .data["demo-cpu"] | del(.data["demo-cpu"])' \
  | kubectl replace -f -
```

For `demo`, put `token-factory` and `demo` in the same command.

## Argo CD output

A site that has its own Argo CD can install the same profile as Argo CD
Applications. The profile stays the single definition: `token-factory argocd`
resolves `extends` and the variables as `install` does, and prints one parent
Application. The parent reads the chart `token-factory/root` from git. That
chart makes one child Application for each package. Git holds no child
Application and no value of the site. The resolved profile is in the parent
object on the cluster.

Run two commands with a cluster-admin kubeconfig of the target:

```bash
# 1. The Secrets, as a Helm release. This also runs the capability check of
#    the whole profile.
token-factory install token-factory --only aiwb-demo-secrets --var domain=<domain>

# 2. The parent Application.
token-factory argocd token-factory --var domain=<domain> \
  --repo-url https://github.com/silogen/cluster-forge --revision <tag> \
  --argocd-namespace argocd --project default | kubectl apply -f -
```

Give the same `--var` values to the two commands. To change a variable or to
upgrade, run `token-factory argocd` again with the new values or the new tag,
and apply the output.

A child applies its chart over an object of the site that has the same name,
also when no Application of the site tracks that object. `install` stops in
that case, a child does not. Thus take out of the parent each package whose
capability the site already gives, for example `cert-manager`,
`gateway-api-crds`, or `kserve-crds` and `kserve`. When two Applications
manage the same objects, both apply them in turns, because both have
self-heal.

A capability can come from a Helm release or from a manual install, not only
from Argo CD. Before you apply the parent, look for these on the target:

```bash
helm list -A
kubectl get crd certificates.cert-manager.io gateways.gateway.networking.k8s.io \
  inferenceservices.serving.kserve.io
kubectl get deployments -A | grep -E 'cert-manager|kserve-controller-manager'
```

For example, KServe in `kserve-system` as a Helm release of the site: take
out `kserve-crds` and `kserve`. Else the children apply their CRDs, webhook
configurations and controller over that release.

For example, when the site brings its own `cluster-tls` Secret, take the
package `selfsigned-tls` out of the parent before you apply it. Under Argo CD
its Certificate overwrites the Secret:

```bash
token-factory argocd token-factory --var domain=<domain> \
  --repo-url https://github.com/silogen/cluster-forge --revision <tag> \
  | yq 'del(.spec.source.helm.valuesObject.packages[] | select(.name == "selfsigned-tls"))' \
  | kubectl apply -f -
```

The `argocd` command leaves out the package `aiwb-demo-secrets`. The package
reads its passwords back with `lookup`, which gives nothing under Argo CD, so
each sync would make new passwords. Step 1 installs it once as a Helm release.
A site can make the same Secrets itself in place of step 1. For the same
reason the output leaves out `seaweedfs`, which only the profile `test-s3`
holds. The `secrets.demo`
probe looks for the Secrets, not for the release.

What the Argo CD of the target must reach:

- The git repository of cluster-forge at the tag of `--revision`: GitHub, or
  a mirror of it.
- `registry-1.docker.io/amdenterpriseai`. Argo CD pulls the OCI chart
  dependencies of the packages `aim-engine`, `aim-engine-crds` and `aiwb`
  from there.

The AppProject of `--project` must allow:

- The git repository as a source.
- The destination `https://kubernetes.default.svc` and every namespace of the
  profile. The table in [Packages](#packages) gives them.
- The namespace of `--argocd-namespace` and the kind `Application` of the
  group `argoproj.io`. The parent makes the children there.
- Cluster-scoped kinds, for example `clusterResourceWhitelist` with group
  `*` and kind `*`. The packages make CRDs, a Namespace, ClusterRoles,
  webhook configurations and cluster-scoped objects of Kyverno, cert-manager
  and the Gateway API.

The children have these settings:

- The sync wave is the position of the package in the profile, so the
  children sync in the install order. Argo CD 3.1 has no health check for
  the kind Application by default, so the parent does not wait for a wave
  to become healthy. The retry policy of each child covers this.
- `syncPolicy.automated` with `prune: false`. An automatic sync never deletes
  an object, so a CRD or a volume claim that leaves a chart stays. A manual
  sync with prune removes the objects that left a chart.
- `syncPolicy.retry`, because an automatic sync does not run again on the
  same commit. A child that syncs before an earlier wave is ready tries again.
- No finalizer. A deleted Application leaves its objects on the cluster.
- `ServerSideApply=true`, because a large CRD does not fit the annotation of a
  client-side apply.
- `CreateNamespace=true` with no `managedNamespaceMetadata`. Argo CD then
  makes the namespace only when it does not exist, and it does not change a
  namespace that exists.
- `ignoreDifferences` with `RespectIgnoreDifferences=true` for three fields
  that change after each sync: the rule fields that Kyverno adds to a
  `ClusterPolicy`, the label `airm.silogen.ai/project-id` of the
  namespace `workbench`, and the `volumeClaimTemplates` of a StatefulSet. The
  aiwb chart gives that label a random value when it renders under Argo CD,
  so the first sync sets it and no sync changes it. The API server adds
  default fields and a status to each volume claim template, and Argo CD
  then shows the StatefulSet as OutOfSync. Thus a change of the storage size
  or the StorageClass of the `postgres` package does not reach a StatefulSet
  that exists, and Argo CD shows no error. Change the volume claim by hand.
- The Helm release name is the package name, so the objects get the names
  that `install` gives them. The Application name is
  `token-factory-<package>`.

`token-factory-aiwb` stays `Progressing`. The aiwb chart always makes an
`OpenTelemetryCollector`, and the profile installs no OpenTelemetry operator,
so the object gets no status. The built-in health check of Argo CD for this
kind waits for that status. A site can add a health override to `argocd-cm`.
The override changes the health of this kind for all Applications of the
site, not only for Token Factory:

```bash
kubectl -n argocd patch cm argocd-cm --type merge -p '{"data":{"resource.customizations.health.opentelemetry.io_OpenTelemetryCollector":"hs = {}\nhs.status = \"Healthy\"\nhs.message = \"Token Factory installs no OpenTelemetry operator\"\nreturn hs\n"}}'
```

No Application has a finalizer, so `kubectl delete application` of the parent
or of a child removes no object of a package. `argocd app delete` and the
delete button of the UI cascade by default; with them use
`--cascade=false`, or the deletion of `token-factory-aiwb` deletes the
namespace `workbench`. There is no removal command for the Argo CD
output. `token-factory uninstall` refuses to run while an Argo CD Application
with a source path in `token-factory/` exists. The Helm release of step 1 owns
the namespaces `dex` and `postgres`, so its removal deletes these namespaces
with the objects that Argo CD put in them, the PostgreSQL volume too.

## Test

```bash
just test                 # no cluster: the profile rules, the drift of the
                          # -cpu copies, the removal plan, the probes and
                          # the model access policy
just smoke                # the core serves a model
just smoke-token-factory  # the same on a token-factory cluster
just smoke-gpu            # a real model on a GPU cluster
just smoke-ui             # login, API, deploy, chat with an API key, 401
                          # without a key and with a wrong key
just seaweedfs-cycle      # add, re-install and purge seaweedfs through the
                          # test-s3 profile
just version-drift        # pins agree with root/values.yaml
```

Each test needs a different cluster:

- `test` and `version-drift` need no cluster.
- `smoke` and `seaweedfs-cycle` need a `default-cpu` cluster. The cycle test
  installs `default-cpu` and `test-s3` on top of it. Its aim-engine package
  takes the `AIMClusterRuntimeConfig`, which the aiwb release owns on a `token-factory`
  cluster.
- `smoke-gpu` needs a `default` cluster.
- `smoke-token-factory` and `smoke-ui` need a `token-factory` cluster.

`just smoke` takes the variables `NAMESPACE`, `AIM_OBJECT` and
`PULL_SECRET_JSON`. `AIM_OBJECT` is the path of an AIMService object.
`smoke-gpu` uses `tests/aimservice-gpu.yaml`, a public model image of
`amdenterpriseai`. `PULL_SECRET_JSON` is optional for it. It lifts the Docker
Hub rate limit of an anonymous pull.

`just smoke` pulls `ghcr.io/silogen/aim-dummy`. The image is public. If your
cluster needs credentials for ghcr.io, set `PULL_SECRET_JSON` to a docker
config JSON before you run it.

## Measure the footprint

```bash
just footprint > /tmp/footprint.md
NAMESPACES="kyverno cert-manager kserve-system aim-system envoy-gateway-system \
  opentelemetry-operator-system postgres dex aiwb" \
  just footprint          # the token-factory namespaces
NAMESPACES="kyverno cert-manager kserve-system aim-system kube-amd-gpu" \
  just footprint          # the default namespaces
```

The script prints markdown: pods, requests and limits per namespace, live usage
from `kubectl top`, the volume claims, and the image size on the node. Run it on
a node to get the image size.

## Packages

| Package | Namespace | Provides | Requires |
|---|---|---|---|
| kyverno | kyverno | policy.kyverno | (none) |
| kyverno-policies-storage-local-path | kyverno | storage.access-mode-mutation | policy.kyverno |
| cert-manager | cert-manager | certificates.cert-manager | (none) |
| amd-gpu-operator | kube-amd-gpu | gpu.amd.operator | certificates.cert-manager |
| amd-gpu-operator-config | kube-amd-gpu | gpu.amd | gpu.amd.operator |
| kserve-crds | kserve-system | serving.kserve.crds | (none) |
| kserve | kserve-system | serving.kserve | serving.kserve.crds, certificates.cert-manager |
| gateway-api-crds | gateway-api | gateway.api.crds | (none) |
| aim-engine-crds | aim-system | inference.aim.crds | (none) |
| aim-engine | aim-system | inference.aim | inference.aim.crds, gateway.api.crds, serving.kserve, storage.default-class |
| aim-catalog | aim-system | catalog.aim | inference.aim |
| seaweedfs-operator (optional) | seaweedfs-operator | storage.s3.operator | (none) |
| seaweedfs (optional) | seaweedfs-instance | storage.s3 | storage.s3.operator, storage.default-class |
| envoy-gateway | envoy-gateway-system | gateway.api | gateway.api.crds |
| selfsigned-tls | envoy-gateway-system | tls.cluster-cert | certificates.cert-manager |
| envoy-gateway-config | envoy-gateway-system | gateway.https | gateway.api, tls.cluster-cert |
| opentelemetry-crds | opentelemetry-operator-system | telemetry.otel.crds | (none) |
| aiwb-demo-secrets | aiwb | secrets.demo | (none) |
| postgres | postgres | database.postgres | storage.default-class, secrets.demo |
| dex | dex | auth.oidc | gateway.https, secrets.demo |
| aiwb | aiwb | workbench.ui | auth.oidc, database.postgres, gateway.https, inference.aim, policy.kyverno, telemetry.otel.crds, secrets.demo |

The last nine rows belong to the `token-factory` profiles. The two `amd-gpu-operator`
rows belong to the GPU profiles only.

Several components ship their CRDs in one chart and objects of those CRDs in
another. Helm builds the whole release manifest before it applies anything, so
one release cannot hold both. Such a component is two packages: `kserve-crds`
and `kserve`, `aim-engine-crds` and `aim-engine`, `seaweedfs-operator` and
`seaweedfs`.

### How to write a package

A package is a directory under `packages/` with four files:

- `Chart.yaml`: an umbrella chart that pins its dependencies. Use
  `file://../../../sources/<path>` for a chart that this repository holds, and
  an `oci://` repository with an exact version for a chart that it does not.
- `Chart.lock`: commit it. `helm dependency build` writes it.
- `values.yaml`: the default values of the package.
- `package.yaml`: the name, the namespace, and the `provides` and `requires`
  capability lists.

One package installs as one Helm release in one namespace. Add a new
capability name to `capabilities.yaml` together with a probe that tells if the
cluster already gives it, and the same probe as Go code in
`installer/probes.go`.

### How to write a profile

A profile is a name and an ordered package list. The list order is the install
order. A `values` block merges on top of the package `values.yaml`.

`extends: <name>` takes the packages of another profile in the same directory.
The base packages come first, an entry with the same name replaces the base
entry in place, and the entries that only the child has follow. A base profile
must not extend a third profile. An entry that replaces a base entry replaces
it as a whole, so it must restate every value of the base entry that it wants
to keep.

A `-cpu` profile is a full copy of its GPU twin, not an `extends` child.
`extends` cannot take a package out of the base list, and the GPU operator must
install before aim-engine. The test `profiles_test.go` checks that the copies
have exactly three differences: the two GPU packages, the catalog family, and
the accelerator detector.

`vars` declares the inputs. `--var name=value` fills one. A variable that the
profile declares as null needs a value and stops the run without one. A
variable that the profile declares as an empty string is optional.
`${name}` in the text of the profile takes the value. A `${name}` that no
profile declares stops the run.

`notes` is printed after a successful install, with the variables filled in.

```yaml
name: my-profile
extends: default
vars:
  domain:
packages:
  - name: aim-engine
    values:
      aim-engine-chart:
        acceleratorDetector:
          enable: true
        clusterRuntimeConfig:
          enable: true
  - name: selfsigned-tls
    values:
      cert-manager-config:
        domain: ${domain}
notes: |
  The cluster answers under ${domain}.
```

## Documents

- [Footprint of default-cpu](docs/footprint-default-cpu.md)
- [Footprint of default](docs/footprint-default.md)
- [Footprint of the token-factory profile](docs/footprint-demo.md)
- [The Token Factory slide](docs/slide-demo.md)
- [The minimal install slide](docs/slide-minimal-install.md)
- [Architecture decision records](docs/adr/)
- [Test plan: token-factory on CPU-only nodes](docs/test-plan-cpu-node.md)
- [Future work](docs/future-work.md)
