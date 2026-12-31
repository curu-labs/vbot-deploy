{{- define "vbot.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-controld" .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "vbot.provisionerdFullname" -}}
{{- printf "%s-provisionerd" .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "vbot.giteaMcpFullname" -}}
{{- printf "%s-gitea-mcp" .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "vbot.feishuChannelFullname" -}}
{{- printf "%s-feishu-channel" .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "vbot.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "vbot.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/component: controld
{{- end -}}

{{- define "vbot.labels" -}}
{{ include "vbot.selectorLabels" . }}
helm.sh/chart: {{ include "vbot.chart" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{- define "vbot.provisionerdSelectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/component: provisionerd
{{- end -}}

{{- define "vbot.provisionerdLabels" -}}
{{ include "vbot.provisionerdSelectorLabels" . }}
helm.sh/chart: {{ include "vbot.chart" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{- define "vbot.giteaMcpSelectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/component: gitea-mcp
{{- end -}}

{{- define "vbot.giteaMcpLabels" -}}
{{ include "vbot.giteaMcpSelectorLabels" . }}
helm.sh/chart: {{ include "vbot.chart" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{- define "vbot.feishuChannelSelectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/component: feishu-channel
{{- end -}}

{{- define "vbot.feishuChannelLabels" -}}
{{ include "vbot.feishuChannelSelectorLabels" . }}
helm.sh/chart: {{ include "vbot.chart" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{- define "vbot.sandboxLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/component: sandbox
helm.sh/chart: {{ include "vbot.chart" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{- define "vbot.sandboxNamespace" -}}
{{- $generated := printf "%s-%s-sandboxes" .Release.Namespace .Release.Name -}}
{{- $name := default $generated .Values.sandbox.namespace -}}
{{- if or (gt (len $name) 63) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $name)) (eq $name "default") (hasPrefix "kube-" $name) -}}
{{- fail "sandbox.namespace must be a dedicated DNS label of at most 63 characters (not default or kube-*)" -}}
{{- end -}}
{{- $name -}}
{{- end -}}

{{- define "vbot.secret" -}}
{{- default (printf "%s-keys" .Release.Name) .Values.existingSecret | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "vbot.claim" -}}
{{- default (printf "%s-data" .Release.Name) .Values.database.sqlite.existingClaim | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "vbot.feishuChannelClaim" -}}
{{- default (printf "%s-feishu-channel-data" .Release.Name) .Values.feishuChannel.database.sqlite.existingClaim | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "vbot.security" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: ["ALL"]
{{- end -}}

{{- define "vbot.image" -}}
{{- $globalRegistry := "" -}}
{{- if .root.Values.global -}}
{{- $globalRegistry = .root.Values.global.imageRegistry | default "" -}}
{{- end -}}
{{- $registry := ($globalRegistry | default .image.registry | default "") | trimSuffix "/" -}}
{{- $repository := .image.repository | trimPrefix "/" -}}
{{- $tag := default .root.Chart.AppVersion .image.tag -}}
{{- if $registry -}}
{{- printf "%s/%s:%s" $registry $repository $tag -}}
{{- else -}}
{{- printf "%s:%s" $repository $tag -}}
{{- end -}}
{{- end -}}
