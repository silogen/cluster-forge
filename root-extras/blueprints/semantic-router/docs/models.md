# Models

This page describes the model settings, and the two models in the defaults of `values.yaml`, which the [Enterprise AI stack](enterprise_ai_stack.md#models) uses. To plug in your own endpoints, see [Models](../README.md#models) in the README.

## Model fields

`config.providers.models` lists the models. The gateway chart builds one AI Gateway backend for each entry from `backend_refs[0].endpoint`, which is `<host>:<port>`.

| Field | Use |
|---|---|
| `name` | The router model name, the `x-vsr-route-model` value, the key of `backends` and of `quota.limits`, and the name in `modelRefs` of `config.recipes`. Names must differ. |
| `provider_model_id` | The id the backend expects: the route's `modelNameOverride` and the quota `modelName` |
| `backend_refs[0].endpoint` | `<host>:<port>` of the backend |
| `config.providers.defaults.model` | The catch-all model |

Settings that the router config has no field for are in `backends`, keyed by model name. A model with no entry is an in-cluster plain-HTTP Service.

| Setting | Use |
|---|---|
| `tls` | Open TLS to the endpoint host, verified against the system CA bundle |
| `schemaPrefix` | Path prefix of the OpenAI API. Chat completions go to `<schemaPrefix>/chat/completions`. |
| `apiKeySecret` | Secret with the upstream key in data key `apiKey` |
| `apiKeyType` | How the key is sent, see [Upstream key types](#upstream-key-types) |
| `apiKeyHeader` | The header name, with `apiKeyType: Header` |

Helm replaces lists, so override `config.providers.models`, `config.providers.defaults`, `config.recipes` and `backends` together. [`examples/complexity-routing-example.md`](../examples/complexity-routing-example.md) shows a complete override.

## Bundled small model

The small model, `meta-llama/Llama-3.2-3B-Instruct`, is served by one of two servers. Enable one, and set the endpoint of `llama-3.2-3b` to its Service:

| Server | Objects | Endpoint | Runs on |
|---|---|---|---|
| `smallModel.vllm` (default) | `Deployment`, `Service` and cache `PersistentVolumeClaim` `vllm-llama-3-2-3b` | `vllm-llama-3-2-3b.semantic-router.svc.cluster.local:80` | CPU: 3 to 8 CPUs, 16 to 24 GiB |
| `smallModel.aim` | `AIMService` `aim-llama-3-2-3b` | `aim-llama-3-2-3b-predictor.semantic-router.svc.cluster.local:80` | `platform: epyc` needs 92 or more EPYC cores; `platform: instinct` needs one AMD Instinct GPU |

`smallModel.vllm` runs `vllm serve` from the AIM EPYC image, so it fits a 16 vCPU node.

Llama models are gated on Hugging Face. The model download reads `HF_TOKEN` from Secret `hf-token`, key `token`, so create it before the model starts.

### AIM on a GPU

`smallModel.aim` needs the AIM engine and, with `platform: instinct`, the AMD GPU operator. For an example of a platform that supplies both, see [Small model on a GPU on the EAI stack](enterprise_ai_stack.md#small-model-on-a-gpu). To serve the model with the AIM engine on a GPU, set in your values file:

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

## Large model

The large model is a route to the AMD LLM gateway, which accepts the key only in header `Ocp-Apim-Subscription-Key`. The gateway chart renders an `AIServiceBackend` with the path prefix `/openai/deployments/<deployment>` and a `Backend` for the upstream key proxy `gpt-5-6-terra-key-proxy`. The proxy is an Envoy `Deployment` that adds the key header and opens TLS to `llm-api.amd.com:443`. The client key stops at `sr-gateway`. To set the key, see [Upstream key on the EAI stack](enterprise_ai_stack.md#upstream-key).

### Upstream key types

`backends.<model>.apiKeyType` selects how the key is sent:

| `apiKeyType` | Header | Sent by |
|---|---|---|
| `Authorization` (default) | `Authorization: Bearer <key>` | `BackendSecurityPolicy` on the AI Gateway |
| `AzureAPIKey` | `api-key: <key>` | `BackendSecurityPolicy` on the AI Gateway |
| `Header` | `<apiKeyHeader>: <key>` | the upstream key proxy (`upstreamKeyProxy`) |

The upstream key proxy reads the key once at start, so restart it after every key change.
