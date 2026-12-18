terraform {
  required_version = ">= 1.11, < 2.0"
  required_providers {
    google  = { source = "hashicorp/google", version = "~> 7.0" }
    datadog = { source = "DataDog/datadog", version = "~> 4.34" }
  }
  backend "gcs" { prefix = "storedog/gcp-integration" }
}

variable "project_id" { type = string }

provider "google" { project = var.project_id }

# The GKE stack already enables Compute, IAM and IAM Credentials.
resource "google_project_service" "integration" {
  for_each = toset([
    "cloudasset.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "monitoring.googleapis.com",
  ])
  service            = each.key
  disable_on_destroy = false
}

resource "google_service_account" "monitoring" {
  account_id   = "storedog-datadog-cloud"
  display_name = "Storedog Datadog cloud monitoring"
}

resource "google_project_iam_member" "monitoring" {
  for_each = toset([
    "roles/browser",
    "roles/cloudasset.viewer",
    "roles/compute.viewer",
    "roles/monitoring.viewer",
  ])
  project = var.project_id
  role    = each.key
  member  = google_service_account.monitoring.member
}

resource "datadog_integration_gcp_sts" "storedog" {
  client_email                              = google_service_account.monitoring.email
  resource_collection_enabled               = true
  is_global_location_enabled                = true
  is_org_folder_resource_collection_enabled = false
  is_cspm_enabled                           = false
  project_filter_configs = [{
    type    = "project_id"
    filters = [var.project_id]
  }]
  depends_on = [google_project_service.integration, google_project_iam_member.monitoring]
}

resource "google_service_account_iam_member" "datadog" {
  service_account_id = google_service_account.monitoring.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${datadog_integration_gcp_sts.storedog.delegate_account_email}"
}
