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

apply_secret() { # <namespace> <name>, KEY=value lines on stdin
  kubectl -n "$1" create secret generic "$2" --from-env-file=/dev/stdin --dry-run=client -o yaml |
    kubectl apply -f -
}

kubectl apply -f deploy/namespaces.yaml
kubectl create namespace datadog --dry-run=client -o yaml | kubectl apply -f -

# Datadog Operator. https://docs.datadoghq.com/containers/datadog_operator/
helm repo add datadog https://helm.datadoghq.com --force-update
helm upgrade --install datadog-operator datadog/datadog-operator --namespace datadog --wait

printf 'api-key=%s\n' "$DD_API_KEY" | apply_secret datadog datadog-secret

# Password for the read-only `datadog` Postgres user. The postgres container creates the
# user with it at startup, and the Agent's Postgres check logs in with it.
pg_password=$(kubectl -n storedog get secret datadog-postgres --ignore-not-found \
  -o jsonpath='{.data.password}' | base64 --decode)
new_pg_password=false
if [[ -z "$pg_password" ]]; then
  pg_password=$(openssl rand -hex 32)
  new_pg_password=true
fi
for namespace in storedog datadog; do
  printf 'password=%s\n' "$pg_password" | apply_secret "$namespace" datadog-postgres
done

envsubst '${DD_SITE}' < deploy/datadog/datadog-agent.yaml | kubectl apply -f -

# Browser RUM settings. The frontend inlines them when it builds at startup.
if [[ -n "${DD_RUM_APPLICATION_ID:-}" ]]; then
  kubectl -n storedog create configmap datadog-rum \
    --from-literal=application-id="$DD_RUM_APPLICATION_ID" \
    --from-literal=client-token="$DD_RUM_CLIENT_TOKEN" \
    --from-literal=site="$DD_SITE" \
    --dry-run=client -o yaml | kubectl apply -f -
fi

# Running pods read these settings only at startup.
if [[ $new_pg_password == true ]] && kubectl -n storedog get statefulset postgres >/dev/null 2>&1; then
  kubectl -n storedog rollout restart statefulset/postgres
  kubectl -n storedog rollout status statefulset/postgres --timeout=15m
fi
if [[ -n "${DD_RUM_APPLICATION_ID:-}" ]] && kubectl -n storedog get deployment frontend >/dev/null 2>&1; then
  kubectl -n storedog rollout restart deployment/frontend
  kubectl -n storedog rollout status deployment/frontend --timeout=15m
fi

# The Operator creates the Agent DaemonSet and Cluster Agent asynchronously.
kubectl -n datadog wait datadogagent/datadog --for=jsonpath='{.status.agent.state}'=Running --timeout=10m
kubectl -n datadog get datadogagent,pods
