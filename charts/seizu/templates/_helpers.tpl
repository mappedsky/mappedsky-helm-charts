{{/*
Expand the name of the chart.
*/}}
{{- define "seizu.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "seizu.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "seizu.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Common labels.
*/}}
{{- define "seizu.labels" -}}
helm.sh/chart: {{ include "seizu.chart" . }}
{{ include "seizu.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
Selector labels.
*/}}
{{- define "seizu.selectorLabels" -}}
app.kubernetes.io/name: {{ include "seizu.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/*
Service account name.
*/}}
{{- define "seizu.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "seizu.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/*
ConfigMap name.
*/}}
{{- define "seizu.configMapName" -}}
{{- printf "%s-config" (include "seizu.fullname" .) -}}
{{- end -}}

{{/*
Secret name.
*/}}
{{- define "seizu.secretName" -}}
{{- default (printf "%s-secret" (include "seizu.fullname" .)) .Values.secrets.existingSecret -}}
{{- end -}}

{{/*
Temporal worker Secret name.
*/}}
{{- define "seizu.temporalWorkerSecretName" -}}
{{- default (printf "%s-temporal-worker-secret" (include "seizu.fullname" .) | trunc 63 | trimSuffix "-") .Values.temporalWorker.secrets.existingSecret -}}
{{- end -}}

{{/*
Image reference.
*/}}
{{- define "seizu.image" -}}
{{- $tag := default .Chart.AppVersion .Values.image.tag -}}
{{- printf "%s:%s" .Values.image.repository $tag -}}
{{- end -}}

{{/*
Cartography worker image reference.
*/}}
{{- define "seizu.cartographyWorkerImage" -}}
{{- $tag := required "cartographyWorker.image.tag is required: the worker is versioned by cartography release, not by Seizu's" .Values.cartographyWorker.image.tag -}}
{{- printf "%s:%s" .Values.cartographyWorker.image.repository $tag -}}
{{- end -}}

{{/*
Cartography worker workload name.
*/}}
{{- define "seizu.cartographyWorkerFullname" -}}
{{- printf "%s-cartography-worker" (include "seizu.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Cartography worker ConfigMap name.
*/}}
{{- define "seizu.cartographyWorkerConfigMapName" -}}
{{- printf "%s-cartography-worker-config" (include "seizu.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Cartography worker Secret name.
*/}}
{{- define "seizu.cartographyWorkerSecretName" -}}
{{- default (printf "%s-cartography-worker-secret" (include "seizu.fullname" .) | trunc 63 | trimSuffix "-") .Values.cartographyWorker.secrets.existingSecret -}}
{{- end -}}

{{/*
Trivy worker image reference.
*/}}
{{- define "seizu.trivyWorkerImage" -}}
{{- $tag := required "trivyWorker.image.tag is required: the worker is versioned by Trivy release, not by Seizu's" .Values.trivyWorker.image.tag -}}
{{- printf "%s:%s" .Values.trivyWorker.image.repository $tag -}}
{{- end -}}

{{/*
Trivy worker workload name.
*/}}
{{- define "seizu.trivyWorkerFullname" -}}
{{- printf "%s-trivy-worker" (include "seizu.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Trivy worker service account name.
*/}}
{{- define "seizu.trivyWorkerServiceAccountName" -}}
{{- if .Values.trivyWorker.serviceAccount.create -}}
{{- default (include "seizu.trivyWorkerFullname" .) .Values.trivyWorker.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.trivyWorker.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/*
Trivy worker ConfigMap name.
*/}}
{{- define "seizu.trivyWorkerConfigMapName" -}}
{{- printf "%s-trivy-worker-config" (include "seizu.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Trivy worker Secret name.
*/}}
{{- define "seizu.trivyWorkerSecretName" -}}
{{- default (printf "%s-trivy-worker-secret" (include "seizu.fullname" .) | trunc 63 | trimSuffix "-") .Values.trivyWorker.secrets.existingSecret -}}
{{- end -}}

{{/*
Render a scalar as a quoted environment-variable value.

Helm parses every unquoted YAML number in a values file as a float64, and Go
renders a float64 of 1e6 or more in scientific notation -- "1e+06" -- which
Seizu's int_env()/float_env() then reject with a ValueError at import, so the
container crashloops. (Values passed with --set arrive as int64 and were never
affected, which is why this only ever bit values-file users.) Integral numbers
are therefore formatted as plain integers; genuine fractions and all other
types render unchanged.

A float64 holds integers exactly only up to 2^53. A larger one has already lost
digits, so it fails the render rather than reaching Seizu changed.
*/}}
{{- define "seizu.envValue" -}}
{{- if kindIs "float64" . -}}
{{- if ge . 9007199254740992.0 -}}
{{- fail (printf "the unquoted number %.0f is too large for YAML to hold exactly: put the value in quotes" .) -}}
{{- end -}}
{{- if eq . (floor .) -}}
{{- printf "%.0f" . | quote -}}
{{- else -}}
{{- /* %v would also go exponential on a large fraction, so fix the precision
       and trim the padding back off. */ -}}
{{- $f := trimSuffix "." (regexReplaceAll "0+$" (printf "%.10f" .) "") -}}
{{- default "0" $f | quote -}}
{{- end -}}
{{- else -}}
{{- . | quote -}}
{{- end -}}
{{- end -}}

{{/*
Fail unless every credential in a map is a string. Takes a dict of the map's
"path" in the values and its "values".

YAML reads an unquoted 0123 or 1e5 as a number and an unquoted no as false, and
what was typed cannot be recovered from the result, so ask for quotes instead of
storing the wrong credential. An empty or unset value passes.
*/}}
{{- define "seizu.requireString" -}}
{{- range $name, $value := .values -}}
{{- if not (or (kindIs "string" $value) (kindIs "invalid" $value)) -}}
{{- fail (printf "%s.%s must be text: put the value in quotes, or use --set-string" $.path $name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
