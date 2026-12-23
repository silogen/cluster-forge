{{- define "wait-for-crds.name" -}}
{{ .Release.Name }}-wait-for-crds
{{- end -}}

{{- define "wait-for-crds.hook" -}}
argocd.argoproj.io/hook: PreSync
argocd.argoproj.io/hook-delete-policy: BeforeHookCreation
{{- end -}}
