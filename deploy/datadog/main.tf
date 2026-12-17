terraform {
  required_version = ">= 1.11, < 2.0"
  required_providers {
    google     = { source = "hashicorp/google", version = "~> 7.0" }
    helm       = { source = "hashicorp/helm", version = "~> 3.0" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.38" }
  }
  backend "gcs" { prefix = "storedog/datadog" }
}

variable "project_id" { type = string }

provider "google" { project = var.project_id }

data "google_container_cluster" "store" {
  name     = "storedog"
  location = "us-east1-b"
}

locals {
  host     = "https://${data.google_container_cluster.store.control_plane_endpoints_config[0].dns_endpoint_config[0].endpoint}"
  deployer = "storedog-deploy@${var.project_id}.iam.gserviceaccount.com"
}

# The public DNS endpoint uses a publicly trusted TLS certificate and requires GCP credentials.
provider "helm" {
  kubernetes = {
    host = local.host
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "gke-gcloud-auth-plugin"
      args        = ["--use_application_default_credentials"]
    }
  }
}

provider "kubernetes" {
  host = local.host
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "gke-gcloud-auth-plugin"
    args        = ["--use_application_default_credentials"]
  }
}

resource "helm_release" "operator" {
  name             = "datadog-operator"
  repository       = "https://helm.datadoghq.com"
  chart            = "datadog-operator"
  version          = "2.33.0"
  namespace        = "datadog"
  create_namespace = true
  atomic           = true
}

resource "google_project_service" "secret_manager" {
  service            = "secretmanager.googleapis.com"
  disable_on_destroy = false
}

# Only the secret's metadata belongs in Terraform. Supply the value directly to Secret Manager.
resource "google_secret_manager_secret" "api_key" {
  secret_id = "storedog-datadog-api-key"
  replication {
    auto {}
  }
  depends_on = [google_project_service.secret_manager]
}

resource "google_secret_manager_secret_iam_member" "deployer" {
  secret_id = google_secret_manager_secret.api_key.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${local.deployer}"
}

# The Operator owns cluster-wide resources. CI applies one Agent and observes its rollout.
resource "kubernetes_role_v1" "agent" {
  metadata {
    name      = "storedog-monitoring"
    namespace = helm_release.operator.namespace
  }
  rule {
    api_groups     = ["datadoghq.com"]
    resources      = ["datadogagents"]
    resource_names = ["datadog"]
    verbs          = ["get", "create", "patch"]
  }
  rule {
    api_groups     = [""]
    resources      = ["secrets"]
    resource_names = ["datadog-secret", "datadog-postgres"]
    verbs          = ["get", "patch"]
  }
  rule {
    api_groups = [""]
    resources  = ["secrets"]
    verbs      = ["create"]
  }
  rule {
    api_groups     = ["apps"]
    resources      = ["daemonsets", "deployments"]
    resource_names = ["datadog-agent", "datadog-cluster-agent"]
    verbs          = ["get", "list", "watch"]
  }
}

resource "kubernetes_role_v1" "postgres" {
  metadata {
    name      = "storedog-monitoring"
    namespace = kubernetes_namespace_v1.app["storedog"].metadata[0].name
  }
  rule {
    api_groups     = [""]
    resources      = ["pods"]
    resource_names = ["postgres-0"]
    verbs          = ["get"]
  }
  rule {
    api_groups     = [""]
    resources      = ["pods/exec"]
    resource_names = ["postgres-0"]
    verbs          = ["get", "create"]
  }
}

resource "kubernetes_role_binding_v1" "deployer" {
  for_each = { agent = kubernetes_role_v1.agent, postgres = kubernetes_role_v1.postgres }
  metadata {
    name      = each.value.metadata[0].name
    namespace = each.value.metadata[0].namespace
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = each.value.metadata[0].name
  }
  subject {
    kind      = "User"
    name      = local.deployer
    api_group = "rbac.authorization.k8s.io"
  }
}
