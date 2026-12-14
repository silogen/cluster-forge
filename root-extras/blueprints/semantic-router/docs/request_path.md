# Request path

The Gateway in `routing.parentRef` terminates TLS and forwards `sr.<domain>` to `sr-gateway`. `sr-gateway` is a Gateway in namespace `semantic-router`. It runs the external processor, the model route, and the API-key policy. The router listens for that processor on port 50051, which needs `gateway.mode: extproc` in the values. The router does not proxy the request.

If the router is unreachable, `failOpen: true` sends requests to the catch-all rule, so the default model answers. `SecurityPolicy` targets `sr-gateway`. It cannot target an `AIGatewayRoute`. Leave the catch-all rule last. Envoy needs a match before it calls the external processor.

## Objects

| Object | Template | Role |
|---|---|---|
| `HTTPRoute` `semantic-router-gateway` | `gateway-routing.yaml` | `sr.<domain>` on the Gateway in `routing.parentRef`, forwarded to `sr-gateway` |
| `Gateway` `sr-gateway` | `sr-gateway.yaml` | HTTP data plane for this router |
| `EnvoyExtensionPolicy` `sr-gateway-extproc` | `sr-gateway-extproc.yaml` | calls the router on port 50051 |
| `AIGatewayRoute` `semantic-router` | `gateway-routing.yaml` | matches `x-vsr-route-model` |
| `AIServiceBackend`, `Backend`, `BackendTLSPolicy`, `BackendSecurityPolicy` | `gateway-routing.yaml` | one set per model |
| `ConfigMap`, `Deployment`, `Service` `<backend>-key-proxy` | `upstream-key-proxy.yaml` | upstream key proxy, one per model with `apiKeyType: Header` |
| `SecurityPolicy` `semantic-router-apikey` | `gateway-routing.yaml` | requires the API key |
| `QuotaPolicy` `<backend>` | `quota.yaml` | token budgets, one policy per model |
| `BackendTrafficPolicy` `semantic-router-ratelimit` | `ratelimit.yaml` | request rate limits, with `rateLimit.enabled`. See [Rate limit](rate_limit.md). |
| `Deployment`, `Service`, `PersistentVolumeClaim` | `vllm.yaml` | the bundled small model, with `smallModel.vllm` |
| `AIMService` | `aimservice.yaml` | the bundled small model, with `smallModel.aim` |
| `Job` `sr-bootstrap` | `bootstrap.yaml` | creates the Secrets |
| `ConfigMap` `semantic-router-dashboard` | `dashboard.yaml` | Grafana dashboard, with `monitoring.dashboard.enabled` |
| `ConfigMap` `semantic-router-dashboard-env` | `dashboard-env.yaml` | Prometheus URL for the vLLM-SR dashboard, with `monitoring.prometheusUrl` |
| `OpenTelemetryCollector` `sr-metrics` | `collector.yaml` | metrics collector, with `monitoring.collector.enabled`. See [Monitoring on the EAI stack](enterprise_ai_stack.md#monitoring). |

## Direct Envoy fallback

Set `routing.mode: envoy` on a cluster that lacks the AI Gateway CRDs, and point `config.providers.models` at in-cluster Services only.

In envoy mode the chart routes each model to its Service. It does not render `sr-gateway`, the AI Gateway route, or the quota policy. This path has no token quota, no rate limit, no per-model schema translation, no external backend, and no `gen_ai_*` metrics.

[`manifests/gateway-routing-direct-envoy.yaml`](../manifests/gateway-routing-direct-envoy.yaml) is an annotated example. The chart does not apply it.
