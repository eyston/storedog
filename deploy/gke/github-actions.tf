# Immutable GitHub repository and owner IDs for eyston/storedog.
locals {
  github_repository_id = "1499610396"
  github_owner_id      = "187389"
}

resource "google_service_account" "deploy" {
  account_id   = "storedog-deploy"
  display_name = "Storedog GitHub Actions deployer"
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "storedog-github"
  display_name              = "Storedog GitHub Actions"
  depends_on                = [google_project_service.required]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  attribute_mapping = {
    "google.subject"          = "assertion.sub"
    "attribute.repository_id" = "assertion.repository_id"
  }
  attribute_condition = join(" && ", [
    "assertion.repository_id == '${local.github_repository_id}'",
    "assertion.repository_owner_id == '${local.github_owner_id}'",
    "assertion.event_name in ['push', 'workflow_dispatch']",
    "assertion.ref == 'refs/heads/main'",
    "assertion.workflow_ref == 'eyston/storedog/.github/workflows/deploy.yml@refs/heads/main'",
  ])
  oidc { issuer_uri = "https://token.actions.githubusercontent.com" }
}

resource "google_service_account_iam_member" "github_deploy" {
  service_account_id = google_service_account.deploy.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository_id/${local.github_repository_id}"
}

resource "google_project_iam_member" "deploy" {
  for_each = toset(["roles/cloudbuild.builds.editor", "roles/container.clusterViewer", "roles/serviceusage.serviceUsageConsumer"])
  project  = var.project_id
  role     = each.key
  member   = google_service_account.deploy.member
}

resource "google_service_account_iam_member" "submit_build" {
  service_account_id = google_service_account.build.name
  role               = "roles/iam.serviceAccountUser"
  member             = google_service_account.deploy.member
}

resource "google_storage_bucket_iam_member" "stage_build" {
  for_each = toset(["roles/storage.bucketViewer", "roles/storage.objectCreator"])
  bucket   = google_storage_bucket.source.name
  role     = each.key
  member   = google_service_account.deploy.member
}

output "github_workload_identity_provider" {
  value = google_iam_workload_identity_pool_provider.github.name
}
