# This stack runs after GKE exists, before the first GitHub deployment.
locals {
  app_namespaces = toset(["storedog", "fake-traffic"])
  deploy_rbac = {
    for object in [
      for doc in split("\n---\n", templatefile("${path.module}/../deployer-rbac.yaml", { PROJECT_ID = var.project_id })) :
      yamldecode(doc)
    ] : "${object.metadata.namespace}/${object.kind}/${object.metadata.name}" => object
  }
}

resource "kubernetes_namespace_v1" "app" {
  for_each = local.app_namespaces
  metadata { name = each.key }
}

resource "kubernetes_manifest" "deploy_rbac" {
  for_each = local.deploy_rbac
  manifest = each.value
  # Terraform takes ownership of these four CI objects from kubectl on migration.
  field_manager {
    name            = "terraform-storedog-bootstrap"
    force_conflicts = true
  }
  depends_on = [kubernetes_namespace_v1.app]
}

# Adopt the objects created by the previous bootstrap on an existing cluster.
# On a new cluster both import sets are empty and Terraform creates the objects.
data "kubernetes_resources" "app_namespace" {
  for_each       = local.app_namespaces
  api_version    = "v1"
  kind           = "Namespace"
  field_selector = "metadata.name=${each.key}"
}

import {
  for_each = toset([for name, result in data.kubernetes_resources.app_namespace : name if length(result.objects) > 0])
  to       = kubernetes_namespace_v1.app[each.key]
  id       = each.key
}

data "kubernetes_resources" "deploy_rbac" {
  for_each       = local.deploy_rbac
  api_version    = each.value.apiVersion
  kind           = each.value.kind
  namespace      = each.value.metadata.namespace
  field_selector = "metadata.name=${each.value.metadata.name}"
}

import {
  for_each = { for key, obj in local.deploy_rbac : key => obj if length(data.kubernetes_resources.deploy_rbac[key].objects) > 0 }
  to       = kubernetes_manifest.deploy_rbac[each.key]
  id       = "apiVersion=${each.value.apiVersion},kind=${each.value.kind},namespace=${each.value.metadata.namespace},name=${each.value.metadata.name}"
}
