{{- define "gpuaas.labels" -}}
app.kubernetes.io/name: gpuaas
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{- define "gpuaas.selector" -}}
app.kubernetes.io/name: gpuaas
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "gpuaas.config" -}}
backend: {{ .Values.backend }}
sizes:
{{ toYaml .Values.sizes }}
{{- if eq .Values.backend "simulator" }}
simulator:
{{ toYaml .Values.simulator | indent 2 }}
{{- else if eq .Values.backend "kubevirt" }}
kubevirt:
{{ toYaml .Values.kubevirt | indent 2 }}
{{- else }}
{{- fail "backend must be simulator or kubevirt" }}
{{- end }}
{{- end -}}
