# Monitoring

The blueprint needs no monitoring stack. Without one, these sources work:

| Source | Shows |
|---|---|
| vLLM-SR dashboard | Configuration, playground, and routing decisions. Its Monitoring pages need Prometheus, see [Connect your monitoring stack](#connect-your-monitoring-stack). |
| `sr-gateway` access log | Each request, with `model`, `api_key_id`, `response_code`, and the token counts `llm_input_token`, `llm_output_token`, `llm_total_token`. |
| Router metrics endpoint | `semantic-router-metrics:9190/metrics`, in Prometheus text format. |

The router never sees the API key, because key auth runs in `sr-gateway`. The access log and the gateway metrics are the only per-key sources.

Follow the access log, then sum the tokens for each key in the last hour:

```bash
SRGW='-n envoy-gateway-system -c envoy -l gateway.envoyproxy.io/owning-gateway-name=sr-gateway'
kubectl logs $SRGW -f \
  | jq -cR 'fromjson? | select(.api_key_id) | {api_key_id, model, response_code, llm_total_token}'
kubectl logs $SRGW --since=1h --tail=-1 \
  | jq -rRn '[inputs | fromjson? | select(.api_key_id)] | group_by(.api_key_id)[]
      | "\(.[0].api_key_id) \(map(.llm_total_token | tonumber? // 0) | add)"'
```

## Connect your monitoring stack

Scrape these targets. Give the router job the name `semantic-router`: the Monitoring pages of the vLLM-SR dashboard query `job="semantic-router"`.

| Target | Namespace | Port | Path | Metrics |
|---|---|---|---|---|
| Service `semantic-router-metrics` | `semantic-router` | `metrics` (9190) | `/metrics` | Router: requests, latency, routing decisions, cache |
| `sr-gateway` proxy pods, container `envoy` | `envoy-gateway-system` | `metrics` (19001) | `/stats/prometheus` | Envoy: status codes, backend responses, quota rejections |
| `sr-gateway` proxy pods, AI Gateway sidecar | `envoy-gateway-system` | `aigw-admin` (1064) | `/metrics` | `gen_ai_*`: requests, tokens, and latency for each `api_key_id` and model |

The `sr-gateway` proxy pods carry the labels `gateway.envoyproxy.io/owning-gateway-name: sr-gateway` and `gateway.envoyproxy.io/owning-gateway-namespace: semantic-router`. A Prometheus scrape configuration for the three targets:

```yaml
scrape_configs:
  - job_name: semantic-router
    kubernetes_sd_configs:
      - role: endpoints
        namespaces: {names: [semantic-router]}
    relabel_configs:
      - source_labels: [__meta_kubernetes_service_name]
        regex: semantic-router-metrics
        action: keep
      - source_labels: [__meta_kubernetes_endpoint_port_name]
        regex: metrics
        action: keep
  - job_name: sr-gateway
    kubernetes_sd_configs:
      - role: pod
        namespaces: {names: [envoy-gateway-system]}
    relabel_configs:
      - source_labels: [__meta_kubernetes_pod_label_gateway_envoyproxy_io_owning_gateway_name]
        regex: sr-gateway
        action: keep
      - source_labels: [__meta_kubernetes_pod_container_port_name]
        regex: metrics|aigw-admin
        action: keep
      - source_labels: [__meta_kubernetes_pod_container_port_name]
        regex: metrics
        replacement: /stats/prometheus
        target_label: __metrics_path__
      - action: labelmap
        regex: __meta_kubernetes_pod_label_(.+)
```

The `labelmap` rule adds the label `gateway_envoyproxy_io_owning_gateway_name`, which the Grafana dashboard filters on. For an example that runs the same two jobs in an OpenTelemetry collector, see [Monitoring on the EAI stack](enterprise_ai_stack.md#monitoring).

## Dashboards

- **vLLM-SR dashboard.** Set `monitoring.prometheusUrl` to the Prometheus query URL, for example `http://prometheus-server.monitoring.svc:80`. The gateway chart puts it in ConfigMap `semantic-router-dashboard-env`, which the dashboard reads at start, so restart the dashboard after a change. The dashboard forwards read queries to that Prometheus, so a dashboard user who can open the Monitoring pages can query every metric in it.
- **Grafana dashboard `Semantic Router`.** It shows requests and tokens for each API key and model, quota rejections, `sr-gateway` and backend status codes, and AI Gateway latency and errors. ConfigMap `semantic-router-dashboard` carries the label `grafana_dashboard`, so a Grafana sidecar that watches that label loads it. Otherwise, import [`chart/dashboards/semantic-router.json`](../chart/dashboards/semantic-router.json) and select the Prometheus data source. Set `monitoring.dashboard.enabled: false` to remove the ConfigMap.

The embedded Grafana and Tracing views of the vLLM-SR dashboard stay empty: they need Grafana dashboard `vllm-semantic-router` and Jaeger, which the blueprint does not supply.

## Alerts

Set the upstream chart value `observability.alerts.enabled: true`. The chart then renders a `PrometheusRule`, which needs the Prometheus Operator.
