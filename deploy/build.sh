#!/usr/bin/env bash
set -euo pipefail

: "${PROJECT_ID:?Set PROJECT_ID to the GCP project containing the storedog cluster}"
: "${SD_TAG:?Set SD_TAG to the revision to build}"
cd "$(dirname "$0")/.."

gcloud builds submit services \
  --project="$PROJECT_ID" --region=us-east1 \
  --config=deploy/cloudbuild.yaml --substitutions="_TAG=$SD_TAG" \
  --service-account="projects/$PROJECT_ID/serviceAccounts/storedog-build@$PROJECT_ID.iam.gserviceaccount.com" \
  --gcs-source-staging-dir="gs://$PROJECT_ID-storedog-builds/source" \
  --suppress-logs
