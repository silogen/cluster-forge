---
status: accepted
date: 2026-12-09
---

# The model routes ask for an Envoy API key

The `token-factory` and `token-factory-cpu` profiles put a `SecurityPolicy`
of Envoy Gateway with `apiKeyAuth` on every model route of
`workloads.<domain>`. The policy reads the keys from the Secret
`model-api-keys` in the namespace of the models. Each entry of the Secret is
one client name and its key. The client sends `Authorization: Bearer <key>`,
as an OpenAI client does. A request without a key or with a wrong key gets
401. `scripts/api-key.sh` adds and revokes keys.

ADR 0007 used a Dex token. A token lives 7 days and cannot be revoked, and at
a real site each client needs an account at the issuer of the site. An FAE
must be able to give a key to a client and take it back.

## Considered options

- The Dex token of ADR 0007. Kept as the package value `modelAuth: jwt`.
- The AIWB API keys of the full cluster-forge installation. Rejected for
  Token Factory: they need OpenBao, External Secrets, the Envoy AI Gateway
  and ai-gateway-discovery.
- Two booleans, one for each policy. Rejected: two policies on one route
  conflict. The one value `modelAuth` takes `apiKey` or `jwt`, and the
  template stops on any other value.

## Consequences

- Each key can call each model.
- Helm and Argo CD do not manage the Secret. The script makes it, so an
  upgrade does not change the keys. Until the first key exists, Envoy
  Gateway refuses each request on the model routes.
- A revoked key stops working when Envoy reads the changed Secret, within
  some seconds.
- The policy sets `sanitize: true`, so the model does not get the key.
