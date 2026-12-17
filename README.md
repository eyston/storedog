# Storedog

Storedog is a storefront for apparel and accessories. Shoppers browse the catalog, add products to a cart, apply discounts, and check out. This repository contains the Next.js storefront, the Rails commerce API, and the services they run with.

## Production

Open [Storedog](https://storedog.eyston.net/products) and sign in with your work Google account. Google Identity-Aware Proxy (IAP) controls access to the storefront and its API routes.

Storedog runs on Google Kubernetes Engine (GKE). The storefront, Rails API, workers and databases run in the `storedog` namespace. Puppeteer runs in `fake-traffic` and shops through the same Nginx service as a browser. PostgreSQL and Redis use persistent disks.

Merging to `main` starts the [production deployment](https://github.com/eyston/storedog/actions/workflows/deploy.yml). Cloud Build publishes the images with the commit SHA as their tag. The GitHub Actions run then applies that revision to GKE and waits for the workloads to become ready.

With `kubectl` connected to the production cluster, forward the internal storefront to your laptop:

```sh
KUBECTL_PORT_FORWARD_WEBSOCKETS=false kubectl -n storedog port-forward --address=127.0.0.1 svc/service-proxy 18081:80
```

Keep the command running and open [the catalog](http://127.0.0.1:18081/products). To follow automated purchases, run `kubectl -n fake-traffic logs -f deployment/puppeteer` and look for `Checkout complete`. See the [GKE deployment guide](./deploy/README.md) to provision the cluster or release a change.

## Run the store locally

From the repository root, with Docker and Compose running:

```sh
docker compose -f docker-compose.dev.yml up --build -d
```

Open [the storefront](http://localhost:8080/products) when the catalog is ready. Add a product to your cart and try checkout. The catalog and checkout details are preloaded. The stack uses development credentials and is intended for local testing with sample data.

A Puppeteer container also shops the store on its own. To watch a purchase go through:

```sh
docker compose -f docker-compose.dev.yml logs -f puppeteer
```

Look for `Checkout complete` after a shopper confirms a purchase. Ctrl-C exits the log stream and leaves the store running. To stop the browsers while you test a change by hand, run `docker compose -f docker-compose.dev.yml stop puppeteer`. To stop the whole stack, omit `puppeteer`.

## Follow a checkout

Requests enter through Nginx. Nginx sends page requests to Next.js and forwards requests under `/services/backend/` to the Rails API. For example, confirming a purchase sends a `PATCH` to `/services/backend/api/v2/storefront/checkout/complete`. Rails uses Spree to update the order in Postgres. Sidekiq processes background jobs using Redis.

| If you’re changing… | Start here |
| --- | --- |
| Product pages, the cart, or checkout | [Storefront](./services/frontend), [checkout API calls](./services/frontend/lib/api/checkout.ts) |
| Catalog data, orders, or background jobs | [Rails backend](./services/backend) |
| Home page banners or discount codes | [Ads service](./services/ads/README.md), [discounts service](./services/discounts/README.md) |
| Routing between the browser and services | [Nginx routes](./services/nginx/default.conf.template) |
| The automated shopper’s journey | [Puppeteer script](./services/puppeteer/scripts/puppeteer.js) |

## Monitor with Datadog

Storedog reports to Datadog. The Datadog Agent collects host, container and Kubernetes metrics, and logs from every container. It also runs the Postgres, Redis and NGINX integrations. Each application service sends APM traces and runtime metrics, and its logs include trace IDs so logs and traces link to each other. The storefront's browser code sends Real User Monitoring (RUM) sessions and browser errors, and requests to Storedog carry trace headers so RUM resources link to backend traces.

| Workload | Datadog `service` | What it sends |
| --- | --- | --- |
| Next.js storefront | `store-frontend` | APM ([`dd-trace`](https://docs.datadoghq.com/tracing/trace_collection/dd_libraries/nodejs/)), logs, browser RUM and logs ([`lib/datadog.ts`](./services/frontend/lib/datadog.ts)) |
| Rails API | `store-backend` | APM ([`datadog` gem](https://docs.datadoghq.com/tracing/trace_collection/dd_libraries/ruby/)), logs |
| Sidekiq worker | `store-worker` | APM, logs |
| Java ads service | `store-ads` | APM ([`dd-java-agent`](https://docs.datadoghq.com/tracing/trace_collection/dd_libraries/java/)), logs |
| Discounts service | `store-discounts` | APM ([`ddtrace`](https://docs.datadoghq.com/tracing/trace_collection/dd_libraries/python/)), logs |
| Nginx service proxy | `service-proxy` | [NGINX](https://docs.datadoghq.com/integrations/nginx/) metrics, access logs |
| Postgres | `postgres` | [Postgres](https://docs.datadoghq.com/integrations/postgres/) metrics, server logs |
| Redis | `redis` | [Redis](https://docs.datadoghq.com/integrations/redisdb/) metrics, logs |
| Puppeteer | `puppeteer` | logs |

Production telemetry is tagged `env:production`, and `version` is the deployed commit SHA. To install the Agent on GKE and turn on RUM, see [Monitor with Datadog](./deploy/README.md#monitor-with-datadog) in the deployment guide.

To send telemetry from your local stack, copy the [environment template](./.env.template) to `.env` and uncomment its Datadog block. Set your API key and site, and set `DD_TRACE_ENABLED=true`. `COMPOSE_PROFILES=datadog` adds the `datadog-agent` service. For RUM, also add a browser RUM application's ID and client token. Without the profile, the Agent doesn't start and tracing stays off.

## Everyday development

The [development Compose file](./docker-compose.dev.yml) mounts the frontend and Rails source into their containers. Next.js runs in development mode. To watch both sides of a request while you work:

```sh
docker compose -f docker-compose.dev.yml logs -f frontend backend
```

Compose supplies defaults for local development. See the [environment template](./.env.template) when you need an override. Set `STOREDOG_URL` to change where the automated shoppers go. Its default, `http://service-proxy:80`, is the address they use **inside** the Compose network.

The [frontend feature flags](./services/frontend/featureFlags.config.json) can reproduce a failing banner ad, intermittent API errors, or a product thumbnail that ignores clicks. The optional `dbm` flag enables a product ticker backed by a long-running query. It also requires the [DBM service](./services/dbm/README.md).

### Updating the seed catalog

Postgres loads the [store snapshot](./services/postgres/db/restore.sql) on initialization. If you intend to keep catalog changes as the new baseline, run `COMPOSE_FILE=docker-compose.dev.yml sh ./scripts/backup-db.sh` from the repository root against the running development database. The [backup script](./scripts/backup-db.sh) replaces the SQL files in `services/postgres/db/`. Review the diff before rebuilding the Postgres image.

## A/B testing ads services

The default banner service runs Java. To compare it with the Python implementation, run both services and set `ADS_A_UPSTREAM`, `ADS_B_UPSTREAM`, and `ADS_B_PERCENT` on the service proxy. Start the second service before routing traffic to it. A percentage of `0` sends all requests to the primary. See the [ads implementations](./services/ads/README.md) and [proxy configuration](./services/nginx/README.md).

## SSL/TLS on the service proxy

Local development serves HTTP. For HTTPS, set `ENABLE_SSL=true` on the proxy and mount a certificate and key at `/etc/nginx/certs/cert.pem` and `/etc/nginx/certs/key.pem`. The proxy exits at startup if it cannot find them locally or in GCP instance metadata.

For an Instruqt VM using external ingress, set these properties on the VM that runs the proxy in the track’s `config.yml`:

```yaml
allow_external_ingress:
  - https
provision_ssl_certificate: true
```

See the [Kubernetes setup guide](./k8s-manifests/README.md) for cluster deployment, including how to run with HTTP on a local cluster.
