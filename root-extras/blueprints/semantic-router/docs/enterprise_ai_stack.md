# vLLM Semantic Router on the Enterprise AI stack

This page shows how the blueprint integrates with the AMD Enterprise AI (EAI) stack that cluster-bloom installs. The [README](../README.md) describes the blueprint itself and the install on any other cluster. Use this page as an example when you integrate the blueprint with your own platform.

A bloomed cluster already has every dependency of the [bare-cluster install](../README.md#install):

| Dependency | EAI stack component |
|---|---|
| Envoy Gateway v1.10.0 with the AI Gateway extension, and the Gateway API CRDs | `envoy-gateway` |
| Inference Extension and AI Gateway CRDs | `inference-extension-crds`, `envoy-ai-gateway-crds` |
| AI Gateway controller | `envoy-ai-gateway` |
| Gateway that terminates TLS for `*.<domain>` | `https` in `envoy-gateway-system`, from `envoy-gateway-config` |
| AIM engine and AMD GPU operator | `aim-engine`, `amd-gpu-operator` |
| OpenTelemetry Operator, Prometheus and Grafana | `opentelemetry-operator`, `otel-lgtm-stack` |

## Install

Every file the Application reads is in the cluster-forge repo. The overlay needs only the `extraApps` entries from [`extraApps.yaml`](../extraApps.yaml). Add them under `extraApps` in `extra-apps-values.yaml` in the cluster-values repo, then commit and push:

```bash
yq eval-all -i 'select(fileIndex == 0) * select(fileIndex == 1)' \
  extra-apps-values.yaml \
  /path/to/cluster-forge/root-extras/blueprints/semantic-router/extraApps.yaml
```

Watch the Applications:

```bash
kubectl get application semantic-router envoy-ai-gateway-ratelimit -n argocd -w
```

`cluster-forge-extras` renders the two Applications. `semantic-router` syncs the router chart and the gateway chart. `envoy-ai-gateway-ratelimit` is the rate-limit service that the quota needs. `selfHeal: true` restores both from git.

Do not list `envoy-ai-gateway-ratelimit` in `enabledApps` as well. Two Applications would own the same objects.

The `semantic-router` Application creates namespace `semantic-router`. Then create the two Secrets of the default [models](#models): the Hugging Face token and the upstream key.

## Values

Both charts read three values files, in this order:

| File | Repo | Contents |
|---|---|---|
| `root-extras/blueprints/semantic-router/values.yaml` | cluster-forge | Defaults for every install |
| `root-extras/blueprints/semantic-router/values_eai.yaml` | cluster-forge | The EAI integration: the collector and the Prometheus URL |
| `extra-apps/semantic-router/values.yaml` | cluster-values | Your overrides. The file is optional. |

The two cluster-forge files come from the cluster-forge revision of the cluster, so a cluster-forge upgrade changes the defaults. The `extraApps` entry sets the hostnames `sr.<domain>` and `sr-dashboard.<domain>` and the dashboard admin e-mail `admin@<domain>` from `global.domain`.

`extra-apps/semantic-router/values.yaml` takes the place of `my-values.yaml` in the README. It needs no models, hostnames or Gateway, because the defaults and the `extraApps` entry supply them.

`targetRevision` of the router chart in `extraApps.yaml` and both image tags in `values.yaml` are one release of the router. Change them together.

## Gateway and TLS

The routes attach to the shared `https` Gateway in `envoy-gateway-system`, which is the default of `routing.parentRef` and `dashboard.httpRoute.parentRef`. That Gateway terminates TLS for `*.<domain>` with the certificate in Secret `cluster-tls`, so `sr.<domain>` and `sr-dashboard.<domain>` need no extra DNS or TLS setup. Its GatewayClass, `envoy-gateway`, is the default of `routing.gatewayClassName`.

## Models

The defaults in `values.yaml` are two models and the recipe that routes to them:

| Route | Prompts | Backend |
|---|---|---|
| `default-route` | Easy and all other prompts | `llama-3.2-3b`, served by vLLM on CPU in the cluster |
| `hard-to-large` | Hard prompts | `gpt-5.6-terra`, behind the AMD LLM gateway (`llm-api.amd.com`) |

The small model needs 3 to 8 CPUs and 16 to 24 GiB on one node. Its cache is PersistentVolumeClaim `vllm-llama-3-2-3b-cache`, 20Gi, in the class of `smallModel.vllm.cache.storageClassName` or the cluster default. The model is gated on Hugging Face, so create Secret `hf-token` with a token that has access to `meta-llama/Llama-3.2-3B-Instruct`:

```bash
kubectl -n semantic-router create secret generic hf-token --from-literal=token=<hugging-face-token>
```

[Models](models.md) describes the servers for the small model and the route to the large model.

### Small model on a GPU

The AIM engine and the AMD GPU operator run on every bloomed cluster, so `smallModel.aim` with `platform: instinct` needs only the values in [AIM on a GPU](models.md#aim-on-a-gpu) and a node with an AMD Instinct GPU.

### Upstream key

The default large model, `gpt-5.6-terra`, is a route to the AMD LLM gateway. Secret `semantic-router-upstream-key` holds the key for that gateway in data key `apiKey`. The bootstrap Job creates the Secret with the value `unset`, so each request to the large model fails until you set the key.

Replace the Secret, and restart the key proxy, which reads the key only at start:

```bash
kubectl -n semantic-router create secret generic semantic-router-upstream-key \
  --from-literal=apiKey=<upstream-key> --dry-run=client -o yaml | kubectl apply -f -
kubectl -n semantic-router rollout restart deployment gpt-5-6-terra-key-proxy
```

## Quota

The `envoy-ai-gateway-ratelimit` Application in `extraApps.yaml` installs the rate-limit service that enforces the `QuotaPolicy`. It deploys `sources/envoy-ai-gateway-ratelimit/0.1.0` at the cluster-forge revision of the cluster.

## Rate limit

Set the `rateLimit` values in `extra-apps/semantic-router/values.yaml`. [Rate limit](rate_limit.md) describes the two types. `Local` needs no other component.

For `Global`, the Redis of the `envoy-ai-gateway-ratelimit` Application holds the counters. Add the rate-limit backend to the `envoy-gateway` app in `values.yaml` of the cluster-values repo, then commit and push:

```yaml
apps:
  envoy-gateway:
    valuesObject:
      config:
        envoyGateway:
          rateLimit:
            backend:
              type: Redis
              redis:
                url: envoy-ai-gateway-ratelimit-redis.envoy-gateway-system.svc.cluster.local:6379
```

Envoy Gateway reads its configuration at start. After the `envoy-gateway` Application syncs, restart it:

```bash
kubectl -n envoy-gateway-system rollout restart deploy/envoy-gateway
```

This configuration applies to every Gateway on the cluster.

## Monitoring

`values_eai.yaml` connects the blueprint to the `otel-lgtm-stack` monitoring stack:

| Part | How it works |
|---|---|
| Collector | `OpenTelemetryCollector` `sr-metrics` in `semantic-router`, run by the OpenTelemetry Operator. It scrapes the router as job `semantic-router` and the `sr-gateway` proxy pods as job `sr-gateway`, and sends the metrics over OTLP to `lgtm-stack.otel-lgtm-stack:4317`. Its scrape jobs are the ones in [Connect your monitoring stack](monitoring.md#connect-your-monitoring-stack). |
| vLLM-SR dashboard | `monitoring.prometheusUrl` is the LGTM Prometheus, `http://lgtm-stack.otel-lgtm-stack.svc.cluster.local:9090`, so the Monitoring pages show the router metrics. |
| Grafana dashboard | The LGTM Grafana sidecar loads ConfigMap `semantic-router-dashboard` into folder `semantic-router`. |
| Access log | `sr-gateway` writes JSON to stdout, which the cluster log collector sends to Loki. |

The collector has a Role in `semantic-router` to discover the router endpoints, and a Role in `envoy-gateway-system` to discover the `sr-gateway` proxy pods. The blueprint pods carry no `prometheus.io` annotations, so the stack's `kubernetes-pods` job does not scrape them a second time.

The vLLM-SR dashboard forwards read queries to the LGTM Prometheus, so a dashboard user who can open the Monitoring pages can query every metric in the cluster. To keep the Monitoring pages empty, set `monitoring.prometheusUrl: ""` in the overlay values file. To stop the collector, set `monitoring.collector.enabled: false`.

An existing cluster gets the collector at the first sync of the `semantic-router` Application at a cluster-forge revision that has it. The dashboard restarts once at that sync, because its pod gets the new `envFrom`.

## Objects

The EAI integration adds these objects to the ones in [Request path](request_path.md#objects):

| Object | Namespace | Template | Role |
|---|---|---|---|
| `OpenTelemetryCollector` `sr-metrics` | `semantic-router` | `collector.yaml` | scrapes the router and `sr-gateway`, sends to LGTM |
| `ServiceAccount`, `Role`, `RoleBinding` `sr-metrics-collector` | `semantic-router`, `envoy-gateway-system` | `collector.yaml` | target discovery for the collector |
| `ConfigMap` `semantic-router-dashboard-env` | `semantic-router` | `dashboard-env.yaml` | the LGTM Prometheus URL for the vLLM-SR dashboard |
