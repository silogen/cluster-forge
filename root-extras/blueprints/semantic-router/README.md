# Blueprint: vLLM Semantic Router

[semantic-router](https://github.com/vllm-project/semantic-router) chooses a
backend model for each request. This blueprint deploys the router, the
dashboard, and the Envoy gateway wiring. Envoy calls the router as an external
processor. The router returns a model name. Envoy sends the request to that
model's backend.

A bloomed cluster has the Gateway API CRDs, the Envoy Gateway CRDs, the AI
Gateway CRDs, and the shared `https` Gateway. The router starts with no vLLM
backend; requests have a destination after you set real models below.

## Install

Every file the Application reads is in the cluster-forge repo. The overlay
needs only the `extraApps.semantic-router` entry from
[`extraApps.yaml`](extraApps.yaml).

Add the entry under `extraApps` in
`extra-apps-values.yaml` in the cluster-values repo, then commit and push:

```bash
yq eval-all -i 'select(fileIndex == 0) * select(fileIndex == 1)' \
  extra-apps-values.yaml \
  /path/to/cluster-forge/root-extras/blueprints/semantic-router/extraApps.yaml
```

Watch the Application:

```bash
kubectl get application semantic-router -n argocd -w
```

`cluster-forge-extras` renders Application `semantic-router`. It syncs the
router chart and the gateway chart with the hostnames `sr-dashboard.<domain>`
and `sr.<domain>`. `selfHeal: true` restores both from git.

The Application reads defaults from this directory at the cluster-forge
revision of the cluster, so a cluster-forge upgrade changes the defaults.
Overrides live in `extra-apps/semantic-router/values.yaml` in the cluster-values
repo. The file is optional.

## API key

`SecurityPolicy` `semantic-router-apikey` reads Secret
`semantic-router-client-keys`. Until the Secret exists, every request returns
401. Each data key is one client; its name becomes `x-api-key-id`. Create the
Secret on the cluster, not in the overlay repo:

```bash
kubectl -n semantic-router create secret generic semantic-router-client-keys \
  --from-literal=my-client="$(openssl rand -hex 32)"
```

## Real models

`config.providers.models` lists the models. The gateway chart builds one AI
Gateway backend for each entry from `backend_refs[0].endpoint`, which is
`<service>.<namespace>.svc.cluster.local:<port>`. `name` is the router model
name, the `x-selected-model` value, and the quota `modelName`.
`provider_model_id` is the id the backend expects. `config.providers.defaults.model`
is the catch-all. Names must differ.

The shipped values name three placeholder models, `unset-small`,
`unset-medium`, and `unset-large`, with one placeholder Service. Override
`config.providers.models`, `config.providers.defaults`, and `config.recipes`
together in the overlay values file. Helm replaces lists, so each list must be
complete.

Keep the two hostnames distinct. `sr-dashboard.<domain>` is the dashboard.
`sr.<domain>` is the router. One hostname for both makes the two HTTPRoutes
conflict.

`routing.parentRef` is the shared Gateway that serves the router hostname.
`routing.gatewayClassName` is the GatewayClass of the router's own Gateway. The
defaults match a bloomed cluster.

The dashboard config page can edit models. A save patches the router
ConfigMap. The next self-heal restores that ConfigMap from the values files.
The dashboard does not write the Envoy Backend. Put the Service address in
`backend_refs[0].endpoint` of the model.

A new cluster uses the same files. Nothing in the platform copies live
vLLM Services into this config.

`examples/complexity-routing-example.md` describes the decision rules in
`config.recipes`.

## Dashboard

As shipped, the dashboard has no admin, and `allowOpenBootstrap` stays false.
The router works. Nobody can log in until you create an admin.

### Startup admin from a Secret

Create Secret `semantic-router-dashboard-admin` in namespace `semantic-router`.
Do not put this Secret in the overlay repo, because the repo would then contain
the password in plain text.

```bash
kubectl -n semantic-router create secret generic semantic-router-dashboard-admin \
  --from-literal=email=admin@<your domain> \
  --from-literal=name=admin \
  --from-literal=password="$(openssl rand -hex 16)" \
  --from-literal=jwt-secret="$(openssl rand -hex 32)"
```

Copy the commented `dashboard.jwtSecret` and `dashboard.extraEnv` blocks from
this directory's `values.yaml` into `extra-apps/semantic-router/values.yaml`.
Commit and push. If these blocks are set and the Secret is absent, the dashboard pod stays in
`CreateContainerConfigError`.

Sign in at `https://sr-dashboard.<domain>` with that email and password.

The dashboard creates the admin only when the email is absent from its
database, so a new password does not replace an existing admin. To create the
admin again, delete the dashboard volume and restart the pod. `jwt-secret`
signs the sessions, so a pod restart does not end them.

### Open bootstrap

Use this for a short demo only. Set `dashboard.allowOpenBootstrap: true` in the overlay values file and
create the admin in the web form. The form is public and has no
authentication until an admin exists. Set `allowOpenBootstrap: false` again
after you create the admin.

## Check a decision

Port 8080 is the management API. It has no public route.

```bash
kubectl -n semantic-router port-forward svc/semantic-router 8080:8080
curl localhost:8080/health
curl -sX POST localhost:8080/api/v1/routing/preview \
  -H 'Content-Type: application/json' \
  -d '{"text":"Write a Python function to implement a binary search tree"}'
```

The response field `selected_model` is the model the router selects. Send
client traffic through the gateway. Use the API key as a bearer token:

```bash
curl https://sr.<domain>/... -H "Authorization: Bearer <key>"
```

A missing or invalid key returns 401. The Secret key name becomes
`x-api-key-id`. Give each client its own key name.

## Request path

The shared `https` Gateway terminates TLS and forwards `sr.<domain>` to
`sr-gateway`. `sr-gateway` is a Gateway in namespace `semantic-router`. It runs
the external processor, the model route, and the API-key policy. The router
listens for that processor on port 50051. The router does not proxy the
request.

| Object | Template | Role |
|---|---|---|
| `HTTPRoute` `semantic-router-gateway` | `gateway-routing.yaml` | `sr.<domain>` on the shared `https` Gateway, forwarded to `sr-gateway` |
| `Gateway` `sr-gateway` | `sr-gateway.yaml` | HTTP data plane for this router |
| `EnvoyExtensionPolicy` `sr-gateway-extproc` | `sr-gateway-extproc.yaml` | calls the router on port 50051 |
| `AIGatewayRoute` `semantic-router` | `gateway-routing.yaml` | matches `x-selected-model` |
| `AIServiceBackend` and `Backend` | `gateway-routing.yaml` | one pair per model |
| `SecurityPolicy` `semantic-router-apikey` | `gateway-routing.yaml` | requires the API key |

`SecurityPolicy` targets `sr-gateway`. It cannot target an `AIGatewayRoute`.
Leave the catch-all rule last. Envoy needs a match before it calls the
external processor.

Commented examples in `chart/templates/gateway-routing.yaml` show a retry
policy, weighted backends, and OpenAI and Anthropic upstreams. An external
HTTPS backend needs a `BackendTLSPolicy`. Set `schema.name` on the
`AIServiceBackend` to `OpenAI` or `Anthropic`.

## Quota

Set `quota.enabled: true` in the overlay values file. The chart renders one
`perModelQuotas` entry per model. `modelName` is that model's `id`. Every key
shares `quota.limit` and `quota.duration`. The default duration is `1h`.
`quota.shadowMode` is `true` by default.

Quota needs `routing.mode: aigw` and app `envoy-ai-gateway-ratelimit` in the
overlay `enabledApps` list. Without that app, a `QuotaPolicy` still loads and
requests succeed. The Service name
`envoy-ai-gateway-ratelimit.envoy-gateway-system` is fixed in the chart. Keep
`quota.shadowMode: true` until the counters match the limit you want.

The controller build for this blueprint counts requests for a distinct client
bucket. Leave token limits unset.

`examples/quota-tiers-example.md` shows a different limit per model and a
higher limit for one named client. For that policy, set `quota.enabled` to
false and add your own `QuotaPolicy` template. Two policies on the same
backends both apply.

## Direct Envoy fallback

Set `routing.mode: envoy` on a cluster that lacks the AI Gateway CRDs. A
bloomed cluster has those CRDs and keeps `routing.mode: aigw`.

In envoy mode the chart routes each model to its Service. It does not render
`sr-gateway`, the AI Gateway route, or the quota policy. This path has no
token quota and no per-model schema translation.

`manifests/gateway-routing-direct-envoy.yaml` is an annotated example. The
chart does not apply it. The comments show retries, weighted backends, and
external providers.

## Storage

`persistence.storageClassName: ""` omits the field. The cluster default
StorageClass applies. The value `"-"` stores an explicit empty class, and the
PVC stays Pending. Set a real class name when the cluster has no default.

## Chart commit

`targetRevision` in `extraApps.yaml` and both image tags in `values.yaml` use
one commit. Config schema is v0.5. Bump the chart commit and both image tags
together. The chart default tag is `latest`.
