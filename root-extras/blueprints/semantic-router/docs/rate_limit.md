# Rate limit

With `rateLimit.enabled: true`, the gateway chart renders `BackendTrafficPolicy` `semantic-router-ratelimit` on `sr-gateway`. [Rate limit](../README.md#rate-limit) in the README lists the values. The policy needs `routing.mode: aigw`.

## Rules

| Rule | Bucket | Limit |
|---|---|---|
| Key | One for each client key, over all models | `rateLimit.perKey` |
| Key and model, one rule for each entry of `config.providers.models` | One for each client key on that model | `rateLimit.perModel`, or `rateLimit.perModel.limits.<model>` |

A request to a model counts in both buckets. The key rule also counts the requests that have no model: when the router is unreachable, the catch-all model answers them.

| Identity | Header | Set by |
|---|---|---|
| Client key | `x-api-key-id` | The API-key policy, to the client id in Secret `semantic-router-client-keys` |
| Model | `x-vsr-route-model` | The router, to the model `name` |

The gateway removes both headers from the client request, so a client cannot select the bucket of a different key or model.

## Behavior

- A request over a limit gets 429 and does not reach the model.
- A request with a missing or invalid key gets 401 and counts in no bucket.
- The router classifies a request before the rate limit applies. The rate limit protects the models, not the router.
- A bucket fills completely one time in each `unit`. A client can send the full limit at once, and up to two times the limit around the start of a new window.
- The rate limit counts requests, not parallel requests. A long completion holds its model for the full duration.
- A change to the values applies without a restart.

A `BackendTrafficPolicy` that targets the route of `sr-gateway` replaces this policy for that route, unless it sets `mergeType: StrategicMerge`.

## Local

`rateLimit.type: Local` keeps the counters in the memory of the `sr-gateway` proxy pod. It needs no other component.

- `sr-gateway` runs one proxy pod. With more pods, each pod counts separately, so a key gets the limit one time for each pod.
- A restart of the proxy pod fills all buckets.
- The policy holds 16 rules, so the limit is 15 models.
- `rateLimit.shadowMode` is not available.

## Global

`rateLimit.type: Global` keeps the counters in Redis, through the rate-limit service of Envoy Gateway. All proxy pods share the counters, and `rateLimit.shadowMode: true` counts the requests and rejects none.

The Redis in `install/ratelimit.yaml` holds the counters. To start the rate-limit service of Envoy Gateway, add these keys to `install/envoy-gateway-values.yaml`:

```yaml
config:
  envoyGateway:
    rateLimit:
      backend:
        type: Redis
        redis:
          url: envoy-ai-gateway-ratelimit-redis.envoy-gateway-system.svc.cluster.local:6379
```

Envoy Gateway reads its configuration at start. Upgrade it, and restart it:

```bash
helm upgrade -i eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 \
  -n envoy-gateway-system -f install/envoy-gateway-values.yaml
kubectl -n envoy-gateway-system rollout restart deploy/envoy-gateway
```

Then set `rateLimit.type: Global` in `my-values.yaml`, and apply the gateway chart again.

This configuration applies to every Gateway of that Envoy Gateway. The rate-limit service of Envoy Gateway is a different service from the one that enforces the quota. Both use the same Redis.

For the same steps on the Enterprise AI stack, see [Rate limit on the EAI stack](enterprise_ai_stack.md#rate-limit).

### Redis

The Global type uses one Redis instance with no persistence, and the rate-limit service fails open, which is the default `rateLimit.failClosed: false` of Envoy Gateway.

| Event | Effect |
|---|---|
| Redis restarts | All counters start from zero. Each key can send one more full limit in the current window. The quota counters in the same Redis also start from zero. |
| Redis or the rate-limit service is unavailable | No request gets 429 until the service answers again. |

A rate limit protects the models from overload. It is not a billing control, so one window of extra requests after a restart is acceptable. A high-availability Redis decreases the time without a rate limit, but its replication is asynchronous, so a failover also loses counters.

## Rate limit and quota

| Property | Rate limit | [Quota](../README.md#quota) |
|---|---|---|
| Unit | Requests | Tokens |
| Count | When the request arrives | When the response ends |
| Bucket | Client key, and client key with model | Client key with model |
| Over the limit | 429 | 429 |

A request that the rate limit rejects does not reach the model, so it uses no tokens of the quota. A request can be below the rate limit and get 429 from a spent quota.
