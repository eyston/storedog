#!/usr/bin/env bash
# Called by release.sh with the target kubeconfig. Terraform provisions the Operator and CI access.
set -euo pipefail
: "${PROJECT_ID:?}" "${DD_SITE:?}" "${KUBECONFIG:?}"

api_key=$(gcloud secrets versions access latest --secret=storedog-datadog-api-key --project="$PROJECT_ID")
: "${api_key:?The storedog-datadog-api-key secret version is empty}"
printf 'DD-API-KEY: %s\n' "$api_key" |
  curl --silent --show-error --fail --max-time 30 --header @- "https://api.${DD_SITE}/api/v1/validate" |
  jq -e '.valid == true' >/dev/null

# The Secret revision in each Agent pod template makes both first install and key rotation observable.
API_KEY_REVISION=$(printf 'api-key=%s\n' "$api_key" |
  kubectl -n datadog create secret generic datadog-secret --from-env-file=/dev/stdin --dry-run=client -o yaml |
  kubectl apply --server-side --field-manager=storedog-setup -f - -o jsonpath='{.metadata.resourceVersion}')
export API_KEY_REVISION

# Keep one authoritative credential. A competing first installer fails on create and can safely retry.
existing=$(kubectl -n datadog get secret datadog-postgres --ignore-not-found -o name)
if [[ -z "$existing" ]]; then
  password=$(openssl rand -hex 32)
  printf 'password=%s\n' "$password" | kubectl -n datadog create secret generic datadog-postgres --from-env-file=/dev/stdin
fi
PG_KEY_REVISION=$(kubectl -n datadog get secret datadog-postgres -o jsonpath='{.metadata.resourceVersion}')
export PG_KEY_REVISION
envsubst '${DD_SITE} ${API_KEY_REVISION} ${PG_KEY_REVISION}' < deploy/datadog/datadog-agent.yaml | kubectl apply --server-side --field-manager=storedog-deploy -f -

# Wait for the Operator to apply this revision before watching either rollout.
for component in daemonset/datadog-agent deployment/datadog-cluster-agent; do
  kubectl -n datadog wait --for=create "$component" --timeout=10m
  kubectl -n datadog wait "$component" \
    --for="jsonpath={.spec.template.metadata.annotations.storedog-api-key-revision}=$API_KEY_REVISION" --timeout=10m
  if [[ "$component" == daemonset/* ]]; then
    kubectl -n datadog wait "$component" \
      --for="jsonpath={.spec.template.metadata.annotations.storedog-db-key-revision}=$PG_KEY_REVISION" --timeout=10m
  fi
  kubectl -n datadog rollout status "$component" --timeout=10m
done
