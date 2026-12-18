terraform {
  required_version = ">= 1.11, < 2.0"
  required_providers {
    datadog = { source = "DataDog/datadog", version = "~> 4.34" }
  }
  backend "gcs" { prefix = "storedog/observability" }
}

locals {
  proxy_tags = ["env:production", "kube_cluster_name:storedog", "service:service-proxy"]
  nginx_tags = concat(local.proxy_tags, ["integration:nginx", "monitor_pack:nginx"])
}

# Open-source NGINX exposes total request counts via stub_status. HTTP status codes
# come from the access log. Group only by code so each code produces one series.
resource "datadog_logs_metric" "nginx_responses" {
  name = "logs.storedog.nginx.responses"
  compute {
    aggregation_type = "count"
  }
  filter {
    query = "kube_cluster_name:storedog kube_namespace:storedog service:service-proxy @http.status_code:*"
  }
  group_by {
    path     = "@http.status_code"
    tag_name = "http_status_code"
  }
}

resource "datadog_monitor" "nginx_5xx" {
  name                = "[Storedog] NGINX returned at least 5 server errors in 5 minutes"
  type                = "query alert"
  query               = "sum(last_5m):sum:${datadog_logs_metric.nginx_responses.name}{http_status_code:5*}.as_count() >= 5"
  message             = "Storedog's production proxy returned at least five HTTP 5xx responses in five minutes. Open the matching NGINX access logs and group by HTTP status and route."
  tags                = local.nginx_tags
  require_full_window = false
  # The error series is sparse. A window with no 5xx events clears this alert.
  on_missing_data = "resolve"
  monitor_thresholds {
    critical = 5
  }
}

resource "datadog_monitor" "nginx_4xx" {
  name                = "[Storedog] NGINX 4xx responses are higher than usual"
  type                = "query alert"
  query               = "avg(last_1h):anomalies(sum:${datadog_logs_metric.nginx_responses.name}{http_status_code:4*}.as_count(), 'basic', 2, direction='above', alert_window='last_15m', interval=60, count_default_zero='true') >= 1"
  message             = "The number of HTTP 4xx responses in the Storedog proxy access logs is above its normal range. Group matching logs by status code and route to investigate."
  tags                = local.nginx_tags
  require_full_window = false
  monitor_thresholds {
    critical          = 1
    critical_recovery = 0
  }
  monitor_threshold_windows {
    trigger_window  = "last_15m"
    recovery_window = "last_15m"
  }
}

resource "datadog_synthetics_test" "public_sign_in" {
  name      = "Storedog public storefront redirects to Google sign-in"
  type      = "api"
  subtype   = "http"
  status    = "live"
  locations = ["aws:us-east-1"]
  tags      = local.proxy_tags
  message   = "The public Storedog catalog should return the Google Identity-Aware Proxy sign-in redirect to a signed-out visitor."
  request_definition {
    method  = "GET"
    url     = "https://storedog.eyston.net/products"
    timeout = 15
  }
  assertion {
    type     = "statusCode"
    operator = "is"
    target   = "302"
  }
  assertion {
    type     = "header"
    property = "location"
    operator = "matches"
    target   = "^https://accounts\\.google\\.com/o/oauth2/v2/auth\\?"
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
