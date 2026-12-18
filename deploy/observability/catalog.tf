variable "project_id" { type = string }

# The private key stays in Synthetics. The lookup returns only its ID and tags.
data "datadog_synthetics_global_variable" "catalog_signing_key" {
  name = "STOREDOG_CATALOG_IAP_SIGNING_KEY"
}

locals {
  catalog_url     = "https://storedog.eyston.net/products"
  catalog_account = "storedog-catalog-probe@${var.project_id}.iam.gserviceaccount.com"
  catalog_key_id = trimprefix(one([
    for tag in data.datadog_synthetics_global_variable.catalog_signing_key.tags :
    tag if startswith(tag, "gcp_key_id:")
  ]), "gcp_key_id:")
}

resource "datadog_synthetics_test" "public_catalog" {
  name      = "Storedog public catalog serves products"
  type      = "api"
  subtype   = "http"
  status    = "live"
  locations = ["aws:us-east-1"]
  tags      = local.proxy_tags
  message   = "An authorized request to the public Storedog catalog must return a product link in the server-rendered HTML."

  request_definition {
    method  = "GET"
    url     = local.catalog_url
    timeout = 15
  }
  config_variable {
    type = "global"
    name = data.datadog_synthetics_global_variable.catalog_signing_key.name
    id   = data.datadog_synthetics_global_variable.catalog_signing_key.id
  }
  request_basicauth {
    type           = "jwt"
    algorithm      = "RS256"
    secret         = "{{ ${data.datadog_synthetics_global_variable.catalog_signing_key.name} }}"
    header         = jsonencode({ kid = local.catalog_key_id })
    payload        = jsonencode({ aud = local.catalog_url, iss = local.catalog_account, sub = local.catalog_account })
    add_claims_iat = true
    add_claims_exp = true
    expires_in     = 300
  }
  assertion {
    type     = "statusCode"
    operator = "is"
    target   = "200"
  }
  assertion {
    type     = "body"
    operator = "matches"
    target   = "href=\"/products/[^\"/?#\\s]+"
  }
  options_list {
    tick_every           = 900
    follow_redirects     = false
    min_location_failed  = 1
    min_failure_duration = 0
    retry {
      count    = 1
      interval = 60000
    }
  }
}
