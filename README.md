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

Before starting either Compose stack, set `DD_API_KEY` and `DD_CLIENT_TOKEN` in the ignored root `.env` file. Use an Astra Test API key for the Agent and the public client token from [Storedog RUM](https://app.datadoghq.com/rum/application/01b8c911-cc43-4f28-a136-62e1e05a0e0a/manage) for the browser. Only the client token belongs in browser code. Without it, RUM logs a warning and stays disabled. Rebuild the frontend after changing browser settings.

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

## Everyday development

The [development Compose file](./docker-compose.dev.yml) mounts the frontend and Rails source into their containers. Next.js runs in development mode. To watch both sides of a request while you work:

```sh
docker compose -f docker-compose.dev.yml logs -f frontend backend
```

Compose supplies defaults for local application settings. See the [environment template](./.env.template) when you need an override. Set `STOREDOG_URL` to change where the automated shoppers go. Its default, `http://service-proxy:80`, is the address they use **inside** the Compose network.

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

## Verify Datadog

The [Docker Agent](https://docs.datadoghq.com/containers/docker/) sees the Docker host (the Linux VM on Colima) and its containers through the Docker socket, host PID namespace and cgroups. Use a trusted host. Both Compose stacks default to `env:local` and `version:dev`. Set `DD_ENV` and `DD_VERSION` to distinguish deployments.

1. Run `docker compose -f docker-compose.dev.yml exec datadog agent status` for development. Check the forwarder, logs and APM sections and confirm host and container metrics in Infrastructure.
2. Follow a checkout with sample data. In Logs Explorer check `env:local` for each service, including Puppeteer, Redis, Nginx and PostgreSQL. PostgreSQL now writes to stderr instead of rotating JSON files. Only explicitly labeled containers opt into [log collection](https://docs.datadoghq.com/logs/log_collection/).
3. In [APM](https://docs.datadoghq.com/tracing/trace_collection/) check frontend, backend, worker, ads and discounts after exercising their routes and jobs. The optional Python ads and DBM images also preload tracing. When run separately, provide DD_AGENT_HOST, DD_SERVICE, DD_ENV and DD_VERSION and configure container log collection.
4. In [Browser RUM](https://docs.datadoghq.com/real_user_monitoring/setup/install/) check Storedog views and same-origin API requests for linked traces. Sessions are sampled at 100% and replay is off.
