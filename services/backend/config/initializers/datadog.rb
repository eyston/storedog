# Datadog APM
#
# The Gemfile loads the `datadog` gem with `require: 'datadog/auto_instrument'`, which
# activates every supported integration (Rails, Active Record, Active Job, Sidekiq,
# Redis, Net::HTTP and others) and adds trace IDs to the JSON request logs written by
# lograge. Service, environment, version, the Agent address and runtime metrics are
# configured with DD_* environment variables in the Compose files and the Kubernetes
# manifests, so the same image reports as `store-backend` (Puma) or `store-worker`
# (Sidekiq).
#
# https://docs.datadoghq.com/tracing/trace_collection/dd_libraries/ruby/
Datadog.configure do |c|
  c.tracing.enabled = false if Rails.env.test?
end
