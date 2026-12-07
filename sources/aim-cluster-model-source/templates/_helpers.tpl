{{/*
Normalize .Values.hardwareFamilies into a clean list of family tokens.
Accepts a native list (the primary path, injected by cluster-bloom) or a
comma-separated string. Trims whitespace and drops empty tokens. Empty input
yields an empty list, which triggers the unfiltered catalog (templates/unfiltered.yaml).
*/}}
{{- define "aim.hardwareFamilies" -}}
{{- $raw := .Values.hardwareFamilies -}}
{{- $out := list -}}
{{- if kindIs "string" $raw -}}
  {{- range (splitList "," $raw) -}}
    {{- $t := trim . -}}
    {{- if $t -}}{{- $out = append $out $t -}}{{- end -}}
  {{- end -}}
{{- else if kindIs "slice" $raw -}}
  {{- range $raw -}}
    {{- $t := trim (toString .) -}}
    {{- if $t -}}{{- $out = append $out $t -}}{{- end -}}
  {{- end -}}
{{- end -}}
{{- $out | toJson -}}
{{- end -}}

{{/*
Normalize an origin list. Accepts a native list or a comma-separated string.
Returns a JSON array. Anything else, including null, yields an empty list.
*/}}
{{- define "aim.originList" -}}
{{- $raw := . -}}
{{- $out := list -}}
{{- if kindIs "string" $raw -}}
  {{- range (splitList "," $raw) -}}
    {{- $t := trim . -}}
    {{- if $t -}}{{- $out = append $out $t -}}{{- end -}}
  {{- end -}}
{{- else if kindIs "slice" $raw -}}
  {{- range $raw -}}
    {{- $t := trim (toString .) -}}
    {{- if $t -}}{{- $out = append $out $t -}}{{- end -}}
  {{- end -}}
{{- end -}}
{{- $out | toJson -}}
{{- end -}}

{{/*
Return "true" when this image passes modelFilters.
An image is kept when its origin code is in includedOrigins and is not in
excludedOrigins. excludedOrigins takes priority. An empty includedOrigins list
keeps no image. When the includedOrigins key is absent, every origin is
included.
*/}}
{{- define "aim.allowModel" -}}
{{- $root := index . 0 -}}
{{- $image := index . 1 -}}
{{- $repo := regexReplaceAll ":.*" $image "" -}}
{{- $catalog := $root.Files.Get "model-attributes.yaml" | fromYaml -}}
{{- $entry := index $catalog.models $repo -}}
{{- if not $entry -}}
{{- fail (printf "AIM model %s has no entry in model-attributes.yaml" $repo) -}}
{{- end -}}
{{- $origin := toString $entry.origin -}}
{{- $filters := $root.Values.modelFilters | default dict -}}
{{- $excluded := include "aim.originList" $filters.excludedOrigins | fromJsonArray -}}
{{- if has $origin $excluded -}}
false
{{- else if not (hasKey $filters "includedOrigins") -}}
true
{{- else if has $origin (include "aim.originList" $filters.includedOrigins | fromJsonArray) -}}
true
{{- else -}}
false
{{- end -}}
{{- end -}}

{{/*
JSON array of images that pass modelFilters. Order follows the input list.
*/}}
{{- define "aim.selectedImages" -}}
{{- $root := index . 0 -}}
{{- $images := index . 1 -}}
{{- $kept := list -}}
{{- range $image := $images -}}
{{- if eq (include "aim.allowModel" (list $root $image)) "true" -}}
{{- $kept = append $kept $image -}}
{{- end -}}
{{- end -}}
{{- $kept | toJson -}}
{{- end -}}

{{/*
One AIMClusterModelSource. Emits nothing when every image is filtered out,
because spec.filters must contain at least one item.
*/}}
{{- define "aim.modelSource" -}}
{{- $root := index . 0 -}}
{{- $name := index . 1 -}}
{{- $images := index . 2 -}}
{{- $selected := include "aim.selectedImages" (list $root $images) | fromJsonArray -}}
{{- if $selected }}
---
apiVersion: aim.eai.amd.com/v1alpha1
kind: AIMClusterModelSource
metadata:
  name: {{ $name }}
spec:
  filters:
{{- range $image := $selected }}
    - image: {{ $image }}
{{- end }}
  maxModels: 100
  registry: docker.io
  syncInterval: 1h
{{- end }}
{{- end -}}
