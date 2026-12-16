terraform {
  required_version = ">= 1.11, < 2.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
  backend "gcs" {
    prefix = "storedog/gke"
  }
}

variable "project_id" {
  type = string
}

locals {
  region = "us-east1"
  zone   = "us-east1-b"
}

provider "google" {
  project = var.project_id
  region  = local.region
  zone    = local.zone
}

resource "google_project_service" "required" {
  for_each = toset([
    "artifactregistry.googleapis.com", "cloudbuild.googleapis.com", "compute.googleapis.com", "container.googleapis.com",
    "iam.googleapis.com", "iamcredentials.googleapis.com", "sts.googleapis.com",
  ])
  service            = each.key
  disable_on_destroy = false
}

resource "google_compute_network" "store" {
  name                    = "storedog"
  auto_create_subnetworks = false
  depends_on              = [google_project_service.required]
}

resource "google_compute_subnetwork" "store" {
  name                     = "storedog"
  network                  = google_compute_network.store.id
  ip_cidr_range            = "10.42.0.0/24"
  private_ip_google_access = true
  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "10.44.0.0/18"
  }
  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.45.0.0/24"
  }
}

resource "google_compute_router" "store" {
  name    = "storedog"
  network = google_compute_network.store.id
}

resource "google_compute_router_nat" "store" {
  name                               = "storedog"
  router                             = google_compute_router.store.name
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"
  subnetwork {
    name                    = google_compute_subnetwork.store.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }
}

resource "google_artifact_registry_repository" "store" {
  repository_id = "storedog"
  location      = local.region
  format        = "DOCKER"
  description   = "Storedog application images"
  depends_on    = [google_project_service.required]
}

resource "google_service_account" "node" {
  account_id   = "storedog-node"
  display_name = "Storedog GKE nodes"
}

resource "google_project_iam_member" "node" {
  project = var.project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = google_service_account.node.member
}

resource "google_artifact_registry_repository_iam_member" "pull" {
  repository = google_artifact_registry_repository.store.name
  location   = local.region
  role       = "roles/artifactregistry.reader"
  member     = google_service_account.node.member
}

resource "google_container_cluster" "store" {
  name                = "storedog"
  location            = local.zone
  network             = google_compute_network.store.id
  subnetwork          = google_compute_subnetwork.store.id
  initial_node_count  = 1
  deletion_protection = false
  release_channel { channel = "REGULAR" }
  logging_config {
    enable_components = ["SYSTEM_COMPONENTS"]
  }
  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
    managed_prometheus { enabled = false }
  }
  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }
  private_cluster_config {
    enable_private_nodes   = true
    master_ipv4_cidr_block = "172.16.42.0/28"
  }
  control_plane_endpoints_config {
    dns_endpoint_config { allow_external_traffic = true }
    ip_endpoints_config { enabled = false }
  }
  workload_identity_config { workload_pool = "${var.project_id}.svc.id.goog" }
  node_config {
    machine_type    = "e2-standard-4"
    disk_type       = "pd-balanced"
    disk_size_gb    = 45
    service_account = google_service_account.node.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    workload_metadata_config { mode = "GKE_METADATA" }
  }
  depends_on = [google_compute_router_nat.store, google_project_iam_member.node, google_artifact_registry_repository_iam_member.pull]
}

resource "google_service_account" "build" {
  account_id   = "storedog-build"
  display_name = "Storedog image builds"
}

resource "google_storage_bucket" "source" {
  name                        = "${var.project_id}-storedog-builds"
  location                    = local.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  lifecycle_rule {
    condition { age = 7 }
    action { type = "Delete" }
  }
}

resource "google_storage_bucket_iam_member" "source_reader" {
  bucket = google_storage_bucket.source.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.build.member
}

resource "google_project_iam_member" "build_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = google_service_account.build.member
}

resource "google_artifact_registry_repository_iam_member" "push" {
  repository = google_artifact_registry_repository.store.name
  location   = local.region
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.build.member
}
