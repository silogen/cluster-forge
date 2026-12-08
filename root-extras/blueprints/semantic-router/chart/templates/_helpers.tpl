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

{{- define "semantic-router-gateway.serviceNamespace" -}}
{{- $parts := splitList "." (include "semantic-router-gateway.host" .) -}}
{{- if lt (len $parts) 2 -}}
{{- fail (printf "endpoint %s must be <service>.<namespace>.svc.cluster.local:<port>" (include "semantic-router-gateway.endpoint" .)) -}}
{{- end -}}
{{- index $parts 1 -}}
{{- end -}}
