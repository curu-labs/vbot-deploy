{{- define "vbot.fullname" -}}
{{- printf "%s-controld" .Release.Name -}}
{{- end -}}

{{- define "vbot.selectorLabels" -}}
app.kubernetes.io/name: vbot
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/component: controld
{{- end -}}

{{- define "vbot.labels" -}}
{{ include "vbot.selectorLabels" . }}
helm.sh/chart: "{{ .Chart.Name }}-{{ .Chart.Version }}"
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{- define "vbot.sandboxNamespace" -}}
{{- $generated := printf "%s-%s-work" .Release.Namespace .Release.Name -}}
{{- $name := default $generated .Values.sandbox.namespace -}}
{{- if or (gt (len $name) 63) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $name)) (eq $name "default") (hasPrefix "kube-" $name) -}}
{{- fail "set sandbox.namespace to a dedicated DNS label of at most 63 characters" -}}
{{- end -}}
{{- $name -}}
{{- end -}}

{{- define "vbot.secret" -}}
{{- default (printf "%s-keys" .Release.Name) .Values.existingSecret -}}
{{- end -}}

{{- define "vbot.claim" -}}
{{- default (printf "%s-data" .Release.Name) .Values.database.sqlite.existingClaim -}}
{{- end -}}

{{- define "vbot.security" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: ["ALL"]
{{- end -}}
