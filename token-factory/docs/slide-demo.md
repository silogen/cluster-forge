# Token Factory: AIMs on a Kubernetes cluster

**AIMs on a Kubernetes cluster, the token-factory profile**

The AI Workbench on an existing cluster, installed by the `token-factory` installer. Log in through Dex, deploy a model from the catalog in the UI, chat with the model, call it with an API key. `token-factory` runs on AMD Instinct GPUs, `token-factory-cpu` on a cluster with no GPU. Not a production installation.

---

## What is included

| Package | Purpose |
|---|---|
| everything in `default` ¹ | Model serving with aim-engine and KServe, the AMD GPU operator |
| envoy-gateway + envoy-gateway-config | Ingress: GatewayClass and the `https` Gateway |
| selfsigned-tls | Self-signed `*.<domain>` certificate through cert-manager |
| opentelemetry-crds | The `OpenTelemetryCollector` CRD, no operator |
| aiwb-demo-secrets | Every Secret, made by the chart itself |
| postgres | One PostgreSQL Pod with one database |
| dex | Dex as the OIDC issuer: one user, one client, state in memory |
| aiwb | AI Workbench API and UI in standalone mode |

¹ cert-manager, the AMD GPU operator, KServe, aim-engine, the AIM catalog and the Kyverno storage policy. `token-factory-cpu` holds the same without the GPU operator.

---

## What is NOT included

- ArgoCD, Gitea, OpenBao, external-secrets, CloudNativePG
- AIRM, Kueue, Kaiwo, cluster-auth, S3, Prometheus
- A load balancer: `ClusterIP` with `externalIPs` is enough

---

## Install

```bash
token-factory install token-factory --var domain=tf.example.com
token-factory install token-factory --no-gpu --var domain=tf.example.com   # token-factory-cpu
```

| Variable | Meaning |
|---|---|
| `domain` | The DNS name of the cluster. A `nip.io` name works. |
| `gatewayServiceType` | `LoadBalancer` by default, `ClusterIP` or `NodePort` otherwise. |
| `gatewayExternalIP` | Node address for the `ClusterIP` Service. |

The install prints the URLs and the login of the Dex user at the end.

---

## Our installation and a customer installation

The two differ in configuration only: the domain name and the way that traffic
reaches the gateway. A customer replaces two packages with their own:
`aiwb-demo-secrets` with their secret management, and `selfsigned-tls` with
their own `cluster-tls` Secret.

---

## Known limits

- The API-key page answers 503. There is no cluster-auth.
- A model route asks for an Envoy API key from one Secret. Each key can call each model.
- Datasets, artifacts and S3-backed models answer "storage unavailable".
- The metrics panels stay empty. There is no Prometheus.
- The browser warns about the self-signed certificate.
- One PostgreSQL Pod, no backup and no high availability.

---

## Footprint (idle, one node)

Measured 2026-09-11, k0s v1.36.2, 16 vCPU / 94 GiB VM, `demo-cpu` (now `token-factory-cpu`).

| | Value |
|---|---|
| Pods at idle | 12 |
| CPU requests | 1330 m |
| Memory requests | 3128 MiB |
| Live CPU / memory of the whole node, k0s included | 681 mCPU / 3539 MiB |
| Container images on the node, k0s included | 119 images, 19 GiB |
| Install time of the demo layer on top of `default-cpu` (first / second run) | 1 min 17 s / 29 s |

See [footprint-demo.md](footprint-demo.md) for the numbers per namespace.
