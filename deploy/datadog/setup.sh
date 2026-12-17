#!/usr/bin/env bash
# Install or update the Datadog Agent on the storedog GKE cluster and create the Datadog
# credentials that the Storedog workloads read. Safe to re-run. See deploy/README.md.
set -euo pipefail

: "${PROJECT_ID:?Set PROJECT_ID to the GCP project containing the storedog cluster}"
: "${DD_API_KEY:?Set DD_API_KEY to a Datadog API key}"
export DD_SITE="${DD_SITE:-datadoghq.com}"
if [[ "${DD_RUM_APPLICATION_ID:+set}" != "${DD_RUM_CLIENT_TOKEN:+set}" ]]; then
  echo "Set both DD_RUM_APPLICATION_ID and DD_RUM_CLIENT_TOKEN, or neither." >&2
  exit 2
fi
cd "$(dirname "$0")/../.."

# Keep the operator's current kubectl context unchanged.
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
export KUBECONFIG="$work_dir/kubeconfig"
gcloud container clusters get-credentials storedog --project="$PROJECT_ID" --zone=us-east1-b --dns-endpoint

kubectl apply -f deploy/namespaces.yaml
kubectl create namespace datadog --dry-run=client -o yaml | kubectl apply -f -

# Datadog Operator. https://docs.datadoghq.com/containers/datadog_operator/
helm repo add datadog https://helm.datadoghq.com --force-update
helm upgrade --install datadog-operator datadog/datadog-operator --version 2.33.0 --namespace datadog --wait

# The Secret revision in each Agent pod template makes both first install and key rotation observable.
API_KEY_REVISION=$(printf 'api-key=%s\n' "$DD_API_KEY" |
  kubectl -n datadog create secret generic datadog-secret --from-env-file=/dev/stdin --dry-run=client -o yaml |
  kubectl apply --server-side --field-manager=storedog-setup -f - -o jsonpath='{.metadata.resourceVersion}')
export API_KEY_REVISION

# Keep one authoritative credential. A competing first installer fails on create and can safely retry.
existing=$(kubectl -n datadog get secret datadog-postgres --ignore-not-found -o name)
if [[ -z "$existing" ]]; then
  password=$(openssl rand -hex 32)
  printf 'password=%s\n' "$password" | kubectl -n datadog create secret generic datadog-postgres --from-env-file=/dev/stdin
fi
pg_secret=$(kubectl -n datadog get secret datadog-postgres -o json)
PG_KEY_REVISION=$(jq -er '.metadata.resourceVersion' <<< "$pg_secret")
pg_password=$(jq -er '.data.password' <<< "$pg_secret" | base64 --decode)
export PG_KEY_REVISION
DATADOG_PG_PASSWORD="$pg_password" ./deploy/datadog/configure-postgres.sh kubectl -n storedog exec -i statefulset/postgres --

envsubst '${DD_SITE} ${API_KEY_REVISION} ${PG_KEY_REVISION}' < deploy/datadog/datadog-agent.yaml | kubectl apply -f -

# Browser RUM settings. The frontend inlines them when it builds at startup.
if [[ -n "${DD_RUM_APPLICATION_ID:-}" ]]; then
  kubectl -n storedog create configmap datadog-rum \
    --from-literal=application-id="$DD_RUM_APPLICATION_ID" \
    --from-literal=client-token="$DD_RUM_CLIENT_TOKEN" \
    --from-literal=site="$DD_SITE" \
    --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n storedog rollout restart deployment/frontend
  kubectl -n storedog rollout status deployment/frontend --timeout=15m
fi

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
