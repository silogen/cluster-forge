# Extras blueprint: vLLM Semantic Router

[semantic-router](https://github.com/vllm-project/semantic-router) chooses a
backend model for each request. This extras blueprint, installed through
cluster-forge `extraApps`, deploys the router, the
dashboard, and the Envoy gateway wiring. Envoy calls the router as an external
processor. The router returns a model name. Envoy sends the request to that
model's backend.

The default install has two routes:

| Route | Prompts | Backend |
|---|---|---|
| `default-route` | Easy and all other prompts | `llama-3.2-3b`, served by vLLM on CPU in the cluster |
| `hard-to-large` | Hard prompts | `gpt-5.6-terra`, behind the AMD LLM gateway (`llm-api.amd.com`) |

The install also provides client API keys, per-key token quotas, a dashboard
admin, metrics, and a Grafana dashboard. A bootstrap Job creates every Secret
that the install needs, so the install works with no manual steps except the
upstream key (see [Upstream key](#upstream-key)).

A bloomed cluster has the Gateway API CRDs, the Envoy Gateway CRDs, the AI
Gateway CRDs, the AIM engine, and the shared `https` Gateway. The small model
runs on CPU.

## Install

Every file the Application reads is in the cluster-forge repo. The overlay
needs only the `extraApps` entries from [`extraApps.yaml`](extraApps.yaml).
Add them under `extraApps` in `extra-apps-values.yaml` in the cluster-values
repo, then commit and push:

```bash
yq eval-all -i 'select(fileIndex == 0) * select(fileIndex == 1)' \
  extra-apps-values.yaml \
  /path/to/cluster-forge/root-extras/blueprints/semantic-router/extraApps.yaml
```

Watch the Applications:

```bash
kubectl get application semantic-router envoy-ai-gateway-ratelimit -n argocd -w
```

`cluster-forge-extras` renders the two Applications. `semantic-router` syncs
the router chart and the gateway chart with the hostnames `sr-dashboard.<domain>`
and `sr.<domain>`. `envoy-ai-gateway-ratelimit` is the rate-limit service that
the quota needs. `selfHeal: true` restores both from git.

The Applications read defaults from this directory at the cluster-forge
revision of the cluster, so a cluster-forge upgrade changes the defaults.
Overrides live in `extra-apps/semantic-router/values.yaml` in the cluster-values
repo. The file is optional.

Do not list `envoy-ai-gateway-ratelimit` in `enabledApps` as well. Two
Applications would own the same objects.

### Bare cluster

A cluster without cluster-forge needs the gateway stack from cluster-forge
`sources/`, a default StorageClass, and Envoy Gateway v1.10.0. Set `CF` to a
cluster-forge checkout:

```bash
CF=/path/to/cluster-forge
S=$CF/root-extras/blueprints/semantic-router
```

Install the AI Gateway CRDs, the controller, and the rate-limit service:

```bash
helm template inference-extension-crds $CF/sources/inference-extension-crds/v1.6.2 \
  | kubectl apply --server-side -f -
helm template aieg-crd $CF/sources/envoy-ai-gateway-crds/v1.3.0 -n envoy-ai-gateway-system \
  | kubectl apply --server-side -f -
kubectl create namespace envoy-ai-gateway-system
helm template aieg $CF/sources/envoy-ai-gateway/v1.3.0 -n envoy-ai-gateway-system \
  --set controller.mcp.sessionEncryption.seed="$(openssl rand -hex 16)" \
  --set controller.fileIDEncryption.seed="$(openssl rand -hex 16)" > aieg.yaml
kubectl apply -f aieg.yaml
helm template ratelimit $CF/sources/envoy-ai-gateway-ratelimit/0.1.0 -n envoy-gateway-system \
  | kubectl apply -n envoy-gateway-system -f -
```

Keep `aieg.yaml` and apply that file again rather than a new render: each
render generates new seeds and a new webhook CA.

Enable the AI Gateway extension in Envoy Gateway, then restart it. The
extension watches the AI Gateway CRDs, which must exist before the restart:

```bash
kubectl -n envoy-gateway-system get cm envoy-gateway-config \
  -o jsonpath='{.data.envoy-gateway\.yaml}' > envoy-gateway.yaml
yq -i '.extensionApis = {"enableBackend": true, "enableLua": true} |
  .extensionManager = (load("'$CF'/root/values.yaml") | .apps["envoy-gateway"].valuesObject.config.envoyGateway.extensionManager)' \
  envoy-gateway.yaml
kubectl -n envoy-gateway-system create cm envoy-gateway-config \
  --from-file=envoy-gateway.yaml --dry-run=client -o yaml | kubectl apply -f -
kubectl -n envoy-gateway-system rollout restart deploy/envoy-gateway
```

Create the namespace and the Hugging Face token for the gated small model:

```bash
kubectl create namespace semantic-router
kubectl -n semantic-router create secret generic hf-token --from-literal=token=<token>
```

Apply the router chart and the gateway chart. Set `routing.gatewayClassName`
to the cluster's Envoy Gateway GatewayClass:

```bash
helm template semantic-router oci://ghcr.io/vllm-project/charts/semantic-router --version 0.5.0 \
  -n semantic-router -f $S/values.yaml --set dashboard.httpRoute.hostname=sr-dashboard.<domain> \
  | kubectl apply -n semantic-router -f -
helm template semantic-router $S/chart -n semantic-router -f $S/values.yaml \
  --set routing.gatewayClassName=<gatewayclass> \
  --set routing.hostname=sr.<domain> --set bootstrap.dashboardAdmin.email=admin@<domain> \
  | kubectl apply -f -
```

The routes attach to the Gateway `https` in `envoy-gateway-system`, which
terminates TLS. Without that Gateway, add `--set dashboard.httpRoute.enabled=false`
to the router chart and reach the router through its inner Gateway:

```bash
kubectl -n envoy-gateway-system port-forward svc/sr-gateway 8080:8080
kubectl -n semantic-router port-forward svc/semantic-router-dashboard 8700:8700
```

## Models

`config.providers.models` lists the models. The gateway chart builds one AI
Gateway backend for each entry from `backend_refs[0].endpoint`, which is
`<host>:<port>`. `name` is the router model name, the `x-vsr-route-model` value,
and the key of `quota.limits`. `provider_model_id` is the id the backend
expects, the route's `modelNameOverride` and the quota `modelName`.
`config.providers.defaults.model` is the catch-all. Names must differ.

Settings that the router config has no field for are in `backends`, keyed by
model name: `tls`, `schemaPrefix`, `apiKeySecret`, `apiKeyType` and
`apiKeyHeader`.

To use other models, override `config.providers.models`,
`config.providers.defaults`, `config.recipes` and `backends` together in the
overlay values file. Helm replaces lists, so each list must be complete.

### Small model

The small model, `meta-llama/Llama-3.2-3B-Instruct`, is served by one of two
servers. Enable one, and set the endpoint of `llama-3.2-3b` to its Service:

| Server | Objects | Endpoint | Runs on |
|---|---|---|---|
| `smallModel.vllm` (default) | `Deployment`, `Service` and cache `PersistentVolumeClaim` `vllm-llama-3-2-3b` | `vllm-llama-3-2-3b.semantic-router.svc.cluster.local:80` | CPU: 3 to 8 CPUs, 16 to 24 GiB |
| `smallModel.aim` | `AIMService` `aim-llama-3-2-3b` | `aim-llama-3-2-3b-predictor.semantic-router.svc.cluster.local:80` | `platform: epyc` needs 92 or more EPYC cores; `platform: instinct` needs one AMD Instinct GPU |

`smallModel.vllm` runs `vllm serve` from the AIM EPYC image, so it fits a
16 vCPU node. To serve the model with the AIM engine on a GPU, set in the
overlay values file:

```yaml
smallModel:
  vllm:
    enabled: false
  aim:
    enabled: true
    platform: instinct
config:
  providers:
    models:
      # The complete list, with the llama-3.2-3b endpoint set to
      # aim-llama-3-2-3b-predictor.semantic-router.svc.cluster.local:80.
```

Llama models are gated on Hugging Face. The model download reads `HF_TOKEN`
from Secret `hf-token`, key `token`, so create it before the model starts:

```bash
kubectl -n semantic-router create secret generic hf-token --from-literal=token=<token>
```

To use a model that already runs, disable both servers and set the endpoint of
the model to its Service.

### Large model

The large model is a route to the AMD LLM gateway, which accepts the key only
in header `Ocp-Apim-Subscription-Key`. The gateway chart renders an
`AIServiceBackend` with the path prefix `/openai/deployments/<deployment>` and
a `Backend` for the upstream key proxy `gpt-5-6-terra-key-proxy`. The proxy is
an Envoy `Deployment` that adds the key header and opens TLS to
`llm-api.amd.com:443`. The client key stops at `sr-gateway`.

#### Upstream key

Secret `semantic-router-upstream-key` holds the key in data key `apiKey`. The
bootstrap Job creates it with the value `unset`, so every request to the large
model fails until you replace it:

```bash
kubectl -n semantic-router create secret generic semantic-router-upstream-key \
  --from-literal=apiKey="$LLM_API_KEY" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n semantic-router rollout restart deployment gpt-5-6-terra-key-proxy
```

The proxy reads the key once at start, so restart it after every key change.

`backends.<model>.apiKeyType` selects how the key is sent:

| `apiKeyType` | Header | Sent by |
|---|---|---|
| `Authorization` | `Authorization: Bearer <key>` | `BackendSecurityPolicy` on the AI Gateway |
| `AzureAPIKey` | `api-key: <key>` | `BackendSecurityPolicy` on the AI Gateway |
| `Header` | `<apiKeyHeader>: <key>` | the upstream key proxy (`upstreamKeyProxy`) |

## API keys

`SecurityPolicy` `semantic-router-apikey` reads Secret
`semantic-router-client-keys`. The bootstrap Job creates it with one client,
`default`. Each data key is one client. The key name becomes `x-api-key-id`, the
bucket for the quota and a field in the access log.

Read the default key:

```bash
kubectl -n semantic-router get secret semantic-router-client-keys \
  -o jsonpath='{.data.default}' | base64 -d; echo
```

Add a client, or rotate its key, with a patch:

```bash
kubectl -n semantic-router patch secret semantic-router-client-keys \
  --type merge -p "{\"stringData\":{\"my-client\":\"$(openssl rand -hex 32)\"}}"
```

Remove a client:

```bash
kubectl -n semantic-router patch secret semantic-router-client-keys \
  --type json -p '[{"op":"remove","path":"/data/my-client"}]'
```

Keep the Secret on the cluster, not in the overlay repo. The bootstrap Job
never changes a Secret that exists. To add clients at install time, set
`bootstrap.clientKeys.clients` in the overlay values file.

Send traffic through the gateway with the key as a bearer token:

```bash
curl https://sr.<domain>/v1/chat/completions \
  -H "Authorization: Bearer <key>" -H 'Content-Type: application/json' \
  -d '{"model":"auto","messages":[{"role":"user","content":"Hello"}]}'
```

A missing or invalid key returns 401. The model names `auto` and `vllm-sr/auto`
select a model with the router. A configured model name, such as
`llama-3.2-3b`, goes to that model.

## Quota

The `QuotaPolicy` is a token budget for each client key and model: each
response charges its `total_tokens`. The defaults are `quota.limit: 200000`
tokens for each hour, and 50000 for `gpt-5.6-terra` (`quota.limits`). Once a
budget is spent, requests get 429 until the window ends. Set
`quota.shadowMode: true` to count without rejecting, and `quota.enabled: false`
to remove the policy. Policy changes apply without restarts.

Enforcement needs the `envoy-ai-gateway-ratelimit` Application and AI Gateway
v1.2.0 or later, which charges each client its own tokens. Without the
Application the `QuotaPolicy` loads and requests succeed. The Service name
`envoy-ai-gateway-ratelimit.envoy-gateway-system` is fixed in the chart.

`examples/quota-tiers-example.md` shows a different limit per model and a
higher limit for one named client. For that policy, set `quota.enabled` to
false and add your own `QuotaPolicy` template. Two policies on the same
backends both apply.

## Monitoring

| Source | How it is collected |
|---|---|
| Router metrics, port 9190 | Pod annotations `prometheus.io/*`. The `kubernetes-pods` collector job scrapes them. |
| `sr-gateway` proxy metrics, port 19001 | Proxy pod annotations in the `EnvoyProxy`. |
| `sr-gateway` access log | JSON on stdout, with `model`, `api_key_id`, and the token counts `llm_input_token`, `llm_output_token`, `llm_total_token`. |
| Grafana dashboard `Semantic Router` | ConfigMap `semantic-router-dashboard`, loaded by the cluster Grafana sidecar. Disable it with `monitoring.dashboard.enabled: false`. |

The dashboard shows request outcomes, status classes, completion, first-response
and routing latency, in-flight requests, router pod count, and the cache hit
rate.

## Dashboard

The bootstrap Job creates Secret `semantic-router-dashboard-admin` with the
admin e-mail `admin@<domain>`, the name `admin`, a random password, and the
key that signs sessions. The dashboard creates the admin at start. Read the
password:

```bash
kubectl -n semantic-router get secret semantic-router-dashboard-admin \
  -o jsonpath='{.data.password}' | base64 -d; echo
```

Sign in at `https://sr-dashboard.<domain>`. The dashboard reads the Secret
only at start. If the dashboard started before the Secret existed, restart it:

```bash
kubectl -n semantic-router rollout restart deploy/semantic-router-dashboard
```

The dashboard creates the admin only when the e-mail is absent from its
database, so a new password does not replace an existing admin. To create the
admin again, delete the dashboard volume and restart the pod.

`allowOpenBootstrap: true` lets the first visitor create the admin. Use it for
a short demo only.

## Check a decision

Port 8080 is the management API. It has no public route.

```bash
kubectl -n semantic-router port-forward svc/semantic-router 8080:8080
curl localhost:8080/health
curl -sX POST localhost:8080/api/v1/routing/preview \
  -H 'Content-Type: application/json' \
  -d '{"text":"Write a Python function to implement a binary search tree"}'
```

The response field `selected_model` is the model the router selects.

## Request path

The shared `https` Gateway terminates TLS and forwards `sr.<domain>` to
`sr-gateway`. `sr-gateway` is a Gateway in namespace `semantic-router`. It runs
the external processor, the model route, and the API-key policy. The router
listens for that processor on port 50051, which needs `gateway.mode: extproc`
in the values. The router does not proxy the request.

| Object | Template | Role |
|---|---|---|
| `HTTPRoute` `semantic-router-gateway` | `gateway-routing.yaml` | `sr.<domain>` on the shared `https` Gateway, forwarded to `sr-gateway` |
| `Gateway` `sr-gateway` | `sr-gateway.yaml` | HTTP data plane for this router |
| `EnvoyExtensionPolicy` `sr-gateway-extproc` | `sr-gateway-extproc.yaml` | calls the router on port 50051 |
| `AIGatewayRoute` `semantic-router` | `gateway-routing.yaml` | matches `x-vsr-route-model` |
| `AIServiceBackend`, `Backend`, `BackendTLSPolicy`, `BackendSecurityPolicy` | `gateway-routing.yaml` | one set per model |
| `ConfigMap`, `Deployment`, `Service` `<backend>-key-proxy` | `upstream-key-proxy.yaml` | upstream key proxy, one per model with `apiKeyType: Header` |
| `SecurityPolicy` `semantic-router-apikey` | `gateway-routing.yaml` | requires the API key |
| `QuotaPolicy` `<backend>` | `quota.yaml` | token budgets, one policy per model |
| `Deployment`, `Service`, `PersistentVolumeClaim` | `vllm.yaml` | the small model, with `smallModel.vllm` |
| `AIMService` | `aimservice.yaml` | the small model, with `smallModel.aim` |
| `Job` `sr-bootstrap` | `bootstrap.yaml` | creates the Secrets |

If the router is unreachable, `failOpen: true` sends requests to the catch-all
rule, so the small model answers. `SecurityPolicy` targets `sr-gateway`. It
cannot target an `AIGatewayRoute`. Leave the catch-all rule last. Envoy needs a
match before it calls the external processor.

## Direct Envoy fallback

Set `routing.mode: envoy` on a cluster that lacks the AI Gateway CRDs, and point
`config.providers.models` at in-cluster Services only.

In envoy mode the chart routes each model to its Service. It does not render
`sr-gateway`, the AI Gateway route, or the quota policy. This path has no
token quota, no per-model schema translation, and no external backend.

`manifests/gateway-routing-direct-envoy.yaml` is an annotated example. The
chart does not apply it.

## Storage

`persistence.storageClassName: ""` omits the field. The cluster default
StorageClass applies. The value `"-"` stores an explicit empty class, and the
PVC stays Pending. Set a real class name when the cluster has no default.

## Chart release

`targetRevision` in `extraApps.yaml` is the upstream release chart
`oci://ghcr.io/vllm-project/charts/semantic-router`. Both image tags in
`values.yaml` use the same release. Bump the three together.
