# Blueprint: vLLM Semantic Router

[vLLM Semantic Router](https://github.com/vllm-project/semantic-router) is a decision layer which gives clients one API for many models. For each request, it evaluates signals from the prompt, such as task complexity, against the decisions in a routing recipe, and selects one of the configured backends: a model in the cluster, or a remote API. Its web dashboard shows the configuration and the routing decisions. See the [upstream documentation](https://vllm-sr.ai/docs/intro/) for more details.

This blueprint installs the router and its dashboard behind an Envoy gateway, on bare metal or on a Kubernetes cluster that you already operate. The gateway checks the client API key, asks the router for a model, sends the request to the backend of that model, and charges the tokens to the quota of the key. [Request path](docs/request_path.md) describes the objects.

You supply the models as OpenAI-compatible endpoints. The example values have two models: hard prompts go to the large model, and all other prompts go to the small model.

For an example of the blueprint integrated with platform components, see [Enterprise AI stack](docs/enterprise_ai_stack.md).

## Contents

- [Prerequisites](#prerequisites)
- [Install](#install)
- [Send a request](#send-a-request)
- [Models](#models)
- [API keys](#api-keys)
- [Quota](#quota)
- [Rate limit](#rate-limit)
- [Dashboard](#dashboard)
- [Monitoring](#monitoring)
- [Storage](#storage)
- [More documentation](#more-documentation)

## Prerequisites

| Item | Requirement |
|---|---|
| Kubernetes | 1.32 or later |
| Tools | `kubectl`, and `helm` 3.8 or later |
| Storage | A default StorageClass. Without one, see [Storage](#storage). |
| Models | An OpenAI-compatible endpoint for each model: a Service in the cluster, or a remote API |
| Gateway with TLS (optional) | A Gateway that terminates TLS for the router hostname and the dashboard hostname, with DNS records. Without it, use port-forwarding. |
| Prometheus and Grafana (optional) | See [Monitoring](#monitoring). |

## Install

Commands listed here should be run from this directory. They read `values.yaml`, the files in `install/`, and the gateway chart in `chart/`.

### 1. Envoy Gateway

Install Envoy Gateway with the AI Gateway extension, and its GatewayClass:

```bash
helm upgrade -i eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 \
  -n envoy-gateway-system --create-namespace -f install/envoy-gateway-values.yaml
kubectl -n envoy-gateway-system wait --timeout=5m deploy/envoy-gateway --for=condition=Available
kubectl apply -f install/gatewayclass.yaml
```

If Envoy Gateway v1.10.0 runs already, do these steps instead:

1. Add the keys in `install/envoy-gateway-values.yaml` to its Helm values, and upgrade it.
2. Restart it with `kubectl -n envoy-gateway-system rollout restart deploy/envoy-gateway`.
3. Set `routing.gatewayClassName` to its GatewayClass in `my-values.yaml` (step 3).

### 2. AI Gateway

Install the AI Gateway CRDs, the AI Gateway controller, and the rate-limit service that enforces the [quota](#quota):

```bash
helm upgrade -i aieg-crd oci://docker.io/envoyproxy/ai-gateway-crds-helm --version v1.3.0 \
  -n envoy-ai-gateway-system --create-namespace
helm upgrade -i aieg oci://docker.io/envoyproxy/ai-gateway-helm --version v1.3.0 \
  -n envoy-ai-gateway-system -f install/ai-gateway-values.yaml
kubectl -n envoy-ai-gateway-system wait --timeout=5m deploy/ai-gateway-controller --for=condition=Available
kubectl apply -f install/ratelimit.yaml
```

### 3. Values file

Start `my-values.yaml` from the example values for the models:

```bash
cp examples/models-values.yaml my-values.yaml
```

In `my-values.yaml`, set the name, the model id and the endpoint of each model. [Models](#models) describes the settings.

Then add the two hostnames, the Gateway that terminates TLS for them, and the e-mail of the dashboard admin:

```yaml
routing:
  hostname: sr.<domain>
  parentRef:
    name: <gateway>
    namespace: <gateway-namespace>
dashboard:
  httpRoute:
    hostname: sr-dashboard.<domain>
    parentRef:
      name: <gateway>
      namespace: <gateway-namespace>
bootstrap:
  dashboardAdmin:
    email: admin@<domain>
```

For an example of such a Gateway, see [Gateway and TLS on the EAI stack](docs/enterprise_ai_stack.md#gateway-and-tls).

Without a Gateway, add these lines instead. You then reach the router and the dashboard with port-forwarding:

```yaml
dashboard:
  httpRoute:
    enabled: false
```

All other changes to the defaults in `values.yaml` also go in `my-values.yaml`. Helm merges maps and replaces lists, so a list in `my-values.yaml` must be complete.

### 4. Router and gateway

Create the namespace, then apply the router chart and the gateway chart. Both charts read the same values files:

```bash
kubectl create namespace semantic-router
helm template semantic-router oci://ghcr.io/vllm-project/charts/semantic-router --version 0.5.0 \
  -n semantic-router -f values.yaml -f my-values.yaml | kubectl apply -n semantic-router -f -
helm template semantic-router ./chart \
  -n semantic-router -f values.yaml -f my-values.yaml | kubectl apply -f -
```

The router downloads its models at the first start. Wait until all pods are ready:

```bash
kubectl -n semantic-router get pods -w
```

Run the two `helm template` commands again after each change to `my-values.yaml`. `kubectl apply` keeps an object that a change removes from the charts, such as the `QuotaPolicy` of a model that you remove. Delete it with `kubectl delete`.

Chart version `0.5.0` and both image tags in `values.yaml`, `v0.5.0`, are one release of the router. Change them together.

## Send a request

Read the key of the default client, and send a request with the key as a bearer token:

```bash
KEY=$(kubectl -n semantic-router get secret semantic-router-client-keys \
  -o jsonpath='{.data.default}' | base64 -d)
curl https://sr.<domain>/v1/chat/completions \
  -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' \
  -d '{"model":"auto","messages":[{"role":"user","content":"Hello"}]}'
```

Without a Gateway, forward the port of `sr-gateway` and send the request to `http://localhost:8080/v1/chat/completions`:

```bash
kubectl -n envoy-gateway-system port-forward svc/sr-gateway 8080:8080
```

| Request | Result |
|---|---|
| Model `auto` or `vllm-sr/auto` | The router selects the model. |
| A model name in `config.providers.models`, such as `small-model` | That model answers. |
| A missing or invalid key | 401 |
| A spent [quota](#quota) | 429 |
| More requests than the [rate limit](#rate-limit) | 429 |

### Check a decision

The management API of the router shows which model the router selects for a prompt, and sends no request to a backend. It is on port 8080 of the router Service and has no public route:

```bash
kubectl -n semantic-router port-forward svc/semantic-router 8081:8080
curl -sX POST localhost:8081/api/v1/routing/preview \
  -H 'Content-Type: application/json' \
  -d '{"text":"Write a Python function to implement a binary search tree"}'
```

The response field `selected_model` is the model that the router selects.

## Models

The router selects among the models in `config.providers.models`. Each model is an OpenAI-compatible endpoint: a Service in the cluster, or a remote API. [`examples/models-values.yaml`](examples/models-values.yaml) has two models, and the recipe that sends hard prompts to `large-model` and all other prompts to `small-model`.

| Setting | Use |
|---|---|
| `name` | The model name in requests, in `quota.limits`, and in the recipe. `config.providers.defaults.model` and each `modelRefs` entry in `config.recipes` must be a `name`. |
| `provider_model_id` | The model id that the endpoint expects |
| `backend_refs[0].endpoint` | `<host>:<port>` of the endpoint |
| `backends.<name>` | For a remote API: `tls: true`, and in `apiKeySecret` the name of a Secret with the key in data key `apiKey` |

For all model settings and the key types for a remote API, see [Models](docs/models.md). For the recipe, see [`examples/complexity-routing-example.md`](examples/complexity-routing-example.md).

The defaults in `values.yaml` are the two models of the Enterprise AI stack, which the example values replace. See [Models on the EAI stack](docs/enterprise_ai_stack.md#models).

## API keys

Secret `semantic-router-client-keys` holds the client keys. Each data key is one client: the name is the client id, and the value is the API key. The client id is the bucket for the quota, and `api_key_id` in the access log and the metrics. The bootstrap Job creates the Secret with one client, `default`.

Add a client, or rotate its key:

```bash
kubectl -n semantic-router patch secret semantic-router-client-keys \
  --type merge -p "{\"stringData\":{\"my-client\":\"$(openssl rand -hex 32)\"}}"
```

Read the key of a client:

```bash
kubectl -n semantic-router get secret semantic-router-client-keys \
  -o jsonpath='{.data.my-client}' | base64 -d; echo
```

Remove a client:

```bash
kubectl -n semantic-router patch secret semantic-router-client-keys \
  --type json -p '[{"op":"remove","path":"/data/my-client"}]'
```

Keep the Secret on the cluster, not in git. The bootstrap Job never changes a Secret that exists. To create more clients at the install, list them in `bootstrap.clientKeys.clients`.

## Quota

Each client key has a token budget for each model. Each response charges its `total_tokens` to the budget. When the budget is spent, requests with that key to that model get 429 until the window ends.

| Value | Default | Use |
|---|---|---|
| `quota.limit` | `200000` | Tokens for each key and model in one window |
| `quota.limits.<model>` | `quota.limit` | The limit for one model |
| `quota.duration` | `1h` | The window |
| `quota.shadowMode` | `false` | `true` counts the tokens and rejects no request |
| `quota.enabled` | `true` | `false` removes the policy |

A change to these values applies without a restart.

The rate-limit service in `install/ratelimit.yaml` enforces the budgets. Without it, the `QuotaPolicy` loads and no request is rejected. The AI Gateway controller finds the service at `envoy-ai-gateway-ratelimit.envoy-gateway-system`, the default of its value `controller.quotaRateLimitServiceAddr`.

For a higher limit for one named client, see [`examples/quota-tiers-example.md`](examples/quota-tiers-example.md). That policy replaces the policy of the chart, so set `quota.enabled: false` with it.

## Rate limit

A rate limit sets the maximum number of requests for each client key in one window: one limit over all models, and one limit for each model. A request over a limit gets 429 and does not reach the model. The quota counts tokens, and the rate limit counts requests.

The rate limit is off by default. Enable it in `my-values.yaml`:

```yaml
rateLimit:
  enabled: true
```

| Value | Default | Use |
|---|---|---|
| `rateLimit.enabled` | `false` | `true` adds the policy |
| `rateLimit.perKey.requests` | `120` | Requests for each key to all models in one window |
| `rateLimit.perKey.unit` | `Minute` | The window: `Second`, `Minute`, `Hour`, `Day`, `Week`, `Month` or `Year` |
| `rateLimit.perModel.requests` | `60` | Requests for each key to one model in one window |
| `rateLimit.perModel.limits.<model>` | `rateLimit.perModel.requests` | The requests for one model |
| `rateLimit.perModel.unit` | `Minute` | The window |
| `rateLimit.type` | `Local` | `Local` counts in the `sr-gateway` proxy pod. `Global` counts in Redis. |
| `rateLimit.shadowMode` | `false` | With `Global`, `true` counts the requests and rejects none |

`Local` needs no other component. For the behavior of each type, and the setup of `Global`, see [Rate limit](docs/rate_limit.md).

## Dashboard

Sign in at `https://sr-dashboard.<domain>` with the e-mail in `bootstrap.dashboardAdmin.email`. Read the password:

```bash
kubectl -n semantic-router get secret semantic-router-dashboard-admin \
  -o jsonpath='{.data.password}' | base64 -d; echo
```

Without a Gateway, forward the port of the dashboard and sign in at `http://localhost:8700`:

```bash
kubectl -n semantic-router port-forward svc/semantic-router-dashboard 8700:8700
```

The bootstrap Job creates Secret `semantic-router-dashboard-admin` with the e-mail, the name `admin`, a random password, and the key that signs the sessions. The dashboard reads the Secret and creates the admin only at start. If the sign-in fails, the dashboard possibly started before the Secret existed. Restart it:

```bash
kubectl -n semantic-router rollout restart deploy/semantic-router-dashboard
```

The dashboard creates the admin only when the e-mail is absent from its database, so a new password in the Secret does not change an admin that exists. To create the admin again, delete the dashboard volume and restart the pod.

`dashboard.allowOpenBootstrap: true` lets the first visitor create the admin. Use it for a short demo only.

## Monitoring

The blueprint needs no monitoring stack: the `sr-gateway` access log records each request with its API key, model and token counts, and the dashboard shows the routing decisions. To connect Prometheus and Grafana, see [Monitoring](docs/monitoring.md).

## Storage

The install creates two PersistentVolumeClaims in the default StorageClass of the cluster. On a cluster with no default StorageClass, set a class for each in `my-values.yaml`:

| PersistentVolumeClaim | Size | Contents | Value |
|---|---|---|---|
| `semantic-router-models` | 10Gi | The models of the router | `persistence.storageClassName` |
| `semantic-router-dashboard-data` | 1Gi | The dashboard admin, evaluation runs and workflows | `dashboard.persistence.storageClassName` |

## More documentation

| Document | Contents |
|---|---|
| [Models](docs/models.md) | All model settings, and the key types for a remote API |
| [Request path](docs/request_path.md) | The objects of the gateway chart, and the fallback without the AI Gateway |
| [Rate limit](docs/rate_limit.md) | The rules of the rate limit, the Local and Global types, and the rate limit with the quota |
| [Monitoring](docs/monitoring.md) | The access log, the Prometheus scrape configuration, the dashboards, and the alerts |
| [Enterprise AI stack](docs/enterprise_ai_stack.md) | The blueprint on the AMD Enterprise AI stack |
| [`examples/models-values.yaml`](examples/models-values.yaml) | Values for two model endpoints and their routing recipe |
| [`examples/complexity-routing-example.md`](examples/complexity-routing-example.md) | A routing recipe that selects the model by prompt complexity |
| [`examples/quota-tiers-example.md`](examples/quota-tiers-example.md) | A quota for each model, and a higher limit for one client |
