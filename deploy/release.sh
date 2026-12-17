#!/usr/bin/env bash
set -euo pipefail

: "${PROJECT_ID:?Set PROJECT_ID to the GCP project containing the storedog cluster}"
: "${SD_TAG:?Set SD_TAG to the image tag from a successful Storedog build}"
export SD_TAG REGISTRY_URL="us-east1-docker.pkg.dev/${PROJECT_ID}/storedog"
# Datadog `env` tag for every workload (tags.datadoghq.com/env and DD_ENV).
export DD_ENV="${DD_ENV:-production}"
cd "$(dirname "$0")/.."

if (( $# > 1 )) || [[ $# == 1 && $1 != --workloads-only ]]; then
  echo "Usage: $0 [--workloads-only]" >&2
  exit 2
fi

# Keep the operator's current kubectl context unchanged.
release_dir=$(mktemp -d)
trap 'rm -rf "$release_dir"' EXIT
export KUBECONFIG="$release_dir/kubeconfig"
gcloud container clusters get-credentials storedog --project="$PROJECT_ID" --zone=us-east1-b --dns-endpoint
if (( $# == 0 )); then
  kubectl apply -f deploy/namespaces.yaml

  # Keep the password already used to initialize the database on a retry.
  secret=$(kubectl -n storedog get secret storedog-secrets --ignore-not-found -o name)
  if [[ -z "$secret" ]]; then
    {
      printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 32)"
      printf 'SECRET_KEY_BASE=%s\n' "$(openssl rand -hex 64)"
    } | kubectl -n storedog create secret generic storedog-secrets --from-env-file=/dev/stdin
  fi
fi

kubectl kustomize k8s-manifests/gke |
  envsubst '${REGISTRY_URL} ${SD_TAG} ${DD_ENV}' > "$release_dir/workloads.yaml"
kubectl apply -f "$release_dir/workloads.yaml"
kubectl -n storedog rollout status statefulset --timeout=15m
kubectl -n storedog rollout status deployment --timeout=15m
kubectl -n fake-traffic rollout status deployment/puppeteer --timeout=5m
