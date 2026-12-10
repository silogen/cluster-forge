{{/*
Helpers take one entry of config.providers.models. Its first backend_ref
endpoint is <service>.<namespace>.svc.cluster.local:<port>.
*/}}
{{- define "semantic-router-gateway.backendName" -}}
{{- . | lower | replace "/" "-" | replace "." "-" | replace "_" "-" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "semantic-router-gateway.endpoint" -}}
{{- $ref := first (required (printf "model %s needs a backend_refs entry" .name) .backend_refs) -}}
{{- required (printf "model %s needs backend_refs[0].endpoint" .name) $ref.endpoint -}}
{{- end -}}

{{- define "semantic-router-gateway.host" -}}
{{- $endpoint := include "semantic-router-gateway.endpoint" . -}}
{{- $parts := splitList ":" $endpoint -}}
{{- if ne (len $parts) 2 -}}
{{- fail (printf "endpoint %s must be <service>.<namespace>.svc.cluster.local:<port>" $endpoint) -}}
{{- end -}}
{{- index $parts 0 -}}
{{- end -}}

{{- define "semantic-router-gateway.port" -}}
{{- index (splitList ":" (include "semantic-router-gateway.endpoint" .)) 1 -}}
{{- end -}}

{{- define "semantic-router-gateway.serviceName" -}}
{{- index (splitList "." (include "semantic-router-gateway.host" .)) 0 -}}
{{- end -}}

{{/*
Envoy config for the upstream key proxy. Takes host, port, header and tls.
*/}}
{{- define "semantic-router-gateway.keyProxyConfig" -}}
static_resources:
  secrets:
    - name: upstream-key
      generic_secret:
        secret:
          filename: /etc/upstream-key/apiKey
  listeners:
    - name: http
      address:
        socket_address: {address: 0.0.0.0, port_value: 8080}
      filter_chains:
        - filters:
            - name: envoy.filters.network.http_connection_manager
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager
                stat_prefix: upstream
                route_config:
                  virtual_hosts:
                    - name: upstream
                      domains: ["*"]
                      routes:
                        - match: {prefix: /}
                          route:
                            cluster: upstream
                            host_rewrite_literal: {{ .host }}
                            timeout: 300s
                http_filters:
                  - name: envoy.filters.http.credential_injector
                    typed_config:
                      "@type": type.googleapis.com/envoy.extensions.filters.http.credential_injector.v3.CredentialInjector
                      overwrite: true
                      credential:
                        name: envoy.http.injected_credentials.generic
                        typed_config:
                          "@type": type.googleapis.com/envoy.extensions.http.injected_credentials.generic.v3.Generic
                          credential:
                            name: upstream-key
                          header: {{ .header }}
                  - name: envoy.filters.http.router
                    typed_config:
                      "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
  clusters:
    - name: upstream
      type: LOGICAL_DNS
      dns_lookup_family: V4_ONLY
      connect_timeout: 10s
      load_assignment:
        cluster_name: upstream
        endpoints:
          - lb_endpoints:
              - endpoint:
                  address:
                    socket_address: {address: {{ .host }}, port_value: {{ .port }}}
      {{- if .tls }}
      transport_socket:
        name: envoy.transport_sockets.tls
        typed_config:
          "@type": type.googleapis.com/envoy.extensions.transport_sockets.tls.v3.UpstreamTlsContext
          sni: {{ .host }}
          common_tls_context:
            validation_context:
              trusted_ca: {filename: /etc/ssl/certs/ca-certificates.crt}
              match_typed_subject_alt_names:
                - san_type: DNS
                  matcher: {exact: {{ .host }}}
      {{- end }}
{{- end -}}

{{- define "semantic-router-gateway.serviceNamespace" -}}
{{- $parts := splitList "." (include "semantic-router-gateway.host" .) -}}
{{- if lt (len $parts) 2 -}}
{{- fail (printf "endpoint %s must be <service>.<namespace>.svc.cluster.local:<port>" (include "semantic-router-gateway.endpoint" .)) -}}
{{- end -}}
{{- index $parts 1 -}}
{{- end -}}
