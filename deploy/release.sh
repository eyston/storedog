#!/usr/bin/env bash
set -euo pipefail

: "${PROJECT_ID:?Set PROJECT_ID to the GCP project containing the storedog cluster}"
# Datadog `env` tag for every workload (tags.datadoghq.com/env and DD_ENV).
export DD_ENV="${DD_ENV:-production}"
cd "$(dirname "$0")/.."

if (( $# > 1 )) || [[ $# == 1 && $1 != --workloads-only && $1 != --bootstrap-only ]]; then
  echo "Usage: $0 [--workloads-only | --bootstrap-only]" >&2
  exit 2
fi

# Keep the operator's current kubectl context unchanged.
release_dir=$(mktemp -d)
trap 'rm -rf "$release_dir"' EXIT
export KUBECONFIG="$release_dir/kubeconfig"
gcloud container clusters get-credentials storedog --project="$PROJECT_ID" --zone=us-east1-b --dns-endpoint
if [[ ${1:-} != --workloads-only ]]; then
  kubectl apply -f deploy/namespaces.yaml

  # Keep the password already used to initialize the database on a retry.
  secret=$(kubectl -n storedog get secret storedog-secrets --ignore-not-found -o name)
  if [[ -z "$secret" ]]; then
    {
      printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 32)"
      printf 'SECRET_KEY_BASE=%s\n' "$(openssl rand -hex 64)"
    } | kubectl -n storedog create secret generic storedog-secrets --from-env-file=/dev/stdin
  fi
  if [[ ${1:-} == --bootstrap-only ]]; then
    exit 0
  fi
fi

: "${SD_TAG:?Set SD_TAG to the image tag from a successful Storedog build}"
: "${DD_RUM_APPLICATION_ID:?Configure the Storedog RUM application ID}"
: "${DD_RUM_CLIENT_TOKEN:?Configure the Storedog browser client token}"
export SD_TAG REGISTRY_URL="us-east1-docker.pkg.dev/${PROJECT_ID}/storedog"
export DD_SITE=datadoghq.com
./deploy/datadog/setup.sh

# Apply the browser settings before the frontend builds its bundle. A change to the ConfigMap
# rolls the frontend even when retrying the same image tag.
RUM_CONFIG_REVISION=$(kubectl -n storedog create configmap datadog-rum \
  --from-literal=application-id="$DD_RUM_APPLICATION_ID" --from-literal=client-token="$DD_RUM_CLIENT_TOKEN" \
  --from-literal=site="$DD_SITE" --dry-run=client -o yaml |
  kubectl apply -f - -o jsonpath='{.metadata.resourceVersion}')
export RUM_CONFIG_REVISION

kubectl kustomize k8s-manifests/gke |
  envsubst '${REGISTRY_URL} ${SD_TAG} ${DD_ENV} ${RUM_CONFIG_REVISION}' > "$release_dir/workloads.yaml"
kubectl apply -f "$release_dir/workloads.yaml"
kubectl -n storedog rollout status statefulset --timeout=15m
# StatefulSet readiness can precede Postgres accepting connections on an initial restore.
export KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false
kubectl -n storedog exec postgres-0 -- sh -ec '
  for i in $(seq 1 150); do
    if pg_isready -q -h 127.0.0.1; then exit 0; fi
    sleep 2
  done
  echo "Postgres did not accept TCP connections within five minutes" >&2
  exit 1'
pg_password=$(kubectl -n datadog get secret datadog-postgres -o jsonpath='{.data.password}' | base64 --decode)
DATADOG_PG_PASSWORD="$pg_password" ./deploy/datadog/configure-postgres.sh kubectl -n storedog exec -i postgres-0 --

kubectl -n storedog rollout status deployment --timeout=15m
kubectl -n fake-traffic rollout status deployment/puppeteer --timeout=5m
