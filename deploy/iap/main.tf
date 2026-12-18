terraform {
  required_version = ">= 1.11, < 2.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
  backend "gcs" {
    prefix = "storedog/iap"
  }
}

variable "project_id" {
  type = string
}

variable "workspace_domain" {
  type        = string
  description = "Google Workspace domain whose users may sign in to Storedog."
}

provider "google" {
  project = var.project_id
}

resource "google_project_service" "iap" {
  service            = "iap.googleapis.com"
  disable_on_destroy = false
}

# GKE keeps this group in sync with the service-proxy pods.
data "google_compute_network_endpoint_group" "proxy" {
  name = "storedog-http"
  zone = "us-east1-b"
}

resource "google_compute_global_address" "store" {
  name = "storedog-https"
}

resource "google_compute_managed_ssl_certificate" "store" {
  name = "storedog-https"
  managed {
    domains = ["storedog.eyston.net"]
  }
}

resource "google_compute_firewall" "proxy" {
  name                    = "storedog-allow-google-proxies"
  network                 = data.google_compute_network_endpoint_group.proxy.network
  source_ranges           = ["35.191.0.0/16", "130.211.0.0/22"]
  target_service_accounts = ["storedog-node@${var.project_id}.iam.gserviceaccount.com"]
  allow {
    protocol = "tcp"
    ports    = ["80"]
  }
}

resource "google_compute_health_check" "proxy" {
  name = "storedog-http"
  http_health_check {
    port_specification = "USE_SERVING_PORT"
    request_path       = "/favicon.ico"
  }
}

resource "google_compute_backend_service" "store" {
  name                  = "storedog-iap"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  protocol              = "HTTP"
  health_checks         = [google_compute_health_check.proxy.id]
  backend {
    group                 = data.google_compute_network_endpoint_group.proxy.self_link
    balancing_mode        = "RATE"
    max_rate_per_endpoint = 100
  }
  iap { enabled = true }
  depends_on = [google_project_service.iap]
}

resource "google_iap_web_backend_service_iam_member" "shoppers" {
  web_backend_service = google_compute_backend_service.store.name
  role                = "roles/iap.httpsResourceAccessor"
  member              = "domain:${var.workspace_domain}"
}

resource "google_service_account" "catalog_probe" {
  account_id   = "storedog-catalog-probe"
  display_name = "Storedog public catalog synthetic test"
}

resource "google_iap_web_backend_service_iam_member" "catalog_probe" {
  web_backend_service = google_compute_backend_service.store.name
  role                = "roles/iap.httpsResourceAccessor"
  member              = "serviceAccount:${google_service_account.catalog_probe.email}"
  condition {
    title      = "catalog_page"
    expression = "request.host == 'storedog.eyston.net' && request.path == '/products'"
  }
}

resource "google_compute_url_map" "store" {
  name            = "storedog-https"
  default_service = google_compute_backend_service.store.id
}

resource "google_compute_target_https_proxy" "store" {
  name             = "storedog-https"
  url_map          = google_compute_url_map.store.id
  ssl_certificates = [google_compute_managed_ssl_certificate.store.id]
}

resource "google_compute_global_forwarding_rule" "store" {
  name                  = "storedog-https"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  port_range            = "443"
  ip_address            = google_compute_global_address.store.address
  target                = google_compute_target_https_proxy.store.id
  depends_on            = [google_iap_web_backend_service_iam_member.shoppers]
}

output "ipv4_address" {
  value       = google_compute_global_address.store.address
  description = "DNS-only A record target for storedog.eyston.net."
}
