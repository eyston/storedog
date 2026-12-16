# Storedog monitoring

Use Astra Test on datadoghq.com. Obtain an Agent API key and the public browser client token from the [Storedog RUM application](https://app.datadoghq.com/rum/application/01b8c911-cc43-4f28-a136-62e1e05a0e0a/manage). Export them as DD_API_KEY and DD_RUM_CLIENT_TOKEN. Never put the API key in browser configuration.

## Compose

Run on a dedicated Docker host. The Agent can inspect the Docker socket and collects host, process and container metrics. Log labels select Storedog containers. Avoid running a second Agent on an already monitored host.

```sh
docker --context colima compose -f docker-compose.yml -f docker-compose.datadog.yml up --build -d
docker --context colima compose -f docker-compose.yml -f docker-compose.datadog.yml exec datadog-agent agent status
```

Use docker-compose.dev.yml as the first file for development. DD_ENV defaults to local and DD_VERSION to dev. Without the overlay, the main images disable tracing and omit RUM unless configured.

## Kubernetes

Build and publish these images first. Use the same SD_TAG for images and telemetry. Create the storedog namespace as described in the [deployment guide](k8s-manifests/README.md). For a new Agent installation run the following. For an existing release apply the equivalent values through its owner. Keep node TCP 8126 accessible only to trusted workloads.

```sh
kubectl create namespace datadog
kubectl -n datadog create secret generic datadog-secret --from-literal=api-key="${DD_API_KEY:?}"
helm install datadog datadog --repo https://helm.datadoghq.com -n datadog -f k8s-manifests/datadog-values.yaml
kubectl -n storedog create secret generic storedog-rum --from-literal=client-token="${DD_RUM_CLIENT_TOKEN:?}"
```

Then render and apply the application manifests per the deployment guide. The frontend needs the token at pod startup because npm run prod builds Next.js then. Restart it after rotation. The optional DBM demo uses the same Agent. Standalone Python ads uses ddtrace-run and needs DD_AGENT_HOST, DD_ENV, DD_VERSION and DD_SERVICE=storedog-ads when deployed separately.

## Verify after rollout

Check Agent status and Infrastructure for the host and containers. Browse the storefront, load ads and discounts, and place an order. Look for service:storedog-* in Logs and APM, including frontend, backend, worker, ads and discounts. Confirm a browser view and same-origin resource links to traces in RUM. Replay is disabled. Review consent requirements before serving real customers.

PostgreSQL sends operational logs to stderr in monitored deployments. These settings replace local JSON rotation and disable logging every SQL statement. Review application log contents before forwarding production traffic.
