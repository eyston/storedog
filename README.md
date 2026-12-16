# Storedog

Storedog is a storefront for apparel and accessories. Shoppers browse the catalog, add products to a cart, apply discounts, and check out. This repository contains the Next.js storefront, the Rails commerce API, and the services they run with.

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

The browser enters through Nginx on port 8080. Nginx sends page requests to Next.js and forwards requests under `/services/backend/` to the Rails API. For example, confirming a purchase sends a `PATCH` to `/services/backend/api/v2/storefront/checkout/complete`. Rails uses Spree to update the order in Postgres. Sidekiq processes background jobs using Redis.

| If you’re changing… | Start here |
| --- | --- |
| Product pages, the cart, or checkout | [Storefront](./services/frontend), [checkout API calls](./services/frontend/lib/api/checkout.ts) |
| Catalog data, orders, or background jobs | [Rails backend](./services/backend) |
| Home page banners or discount codes | [Ads service](./services/ads/README.md), [discounts service](./services/discounts/README.md) |
| Routing between the browser and services | [Nginx routes](./services/nginx/default.conf.template) |
| The automated shopper’s journey | [Puppeteer script](./services/puppeteer/scripts/puppeteer.js) |

## Run with Datadog

### Docker Compose

Add the [Datadog overlay](./docker-compose.datadog.yml) to either Compose file. Supply the Agent’s `DD_API_KEY` in your shell or untracked `.env`. Set `DD_SITE` for your organization (defaults to `datadoghq.com`) and choose `DD_ENV` for this deployment (defaults to `storedog-dev`). For browser RUM, also supply the Browser application's `DD_RUM_APPLICATION_ID` and public `DD_RUM_CLIENT_TOKEN`. The frontend reads those values when Next.js builds or starts.

```sh
export DD_VERSION=$(git rev-parse --short HEAD)
docker compose -f docker-compose.dev.yml -f docker-compose.datadog.yml up -d --build
```

If you already ran the development stack before adding the browser SDK, refresh the frontend’s anonymous `node_modules` volume after the build:

```sh
docker compose -f docker-compose.dev.yml -f docker-compose.datadog.yml up -d --no-deps --force-recreate --renew-anon-volumes frontend
```

The optional `ads-python` and `dbm` profiles use the same Agent. To exercise Python ads, enable its profile and set `ADS_B_PERCENT` to a nonzero percentage. For the product ticker, enable the `dbm` profile and its [frontend feature flag](./services/frontend/featureFlags.config.json).

### Kubernetes and Render

For Kubernetes, install the node Agents and enable tracing in the application namespaces before rolling out the new images. The manifests include log sources and service tags for the base workloads and the optional ads/DBM workloads. See the [Kubernetes setup](./k8s-manifests/README.md#datadog).

The [Render Blueprint](./services/backend/render.yaml) deploys the standalone Rails service, its database and a private APM Agent. Set the Agent's secret API key when creating the Blueprint, choose the correct Datadog site, and deploy the Rails service and Agent in the same region. To collect Render-managed resource metrics and logs, a workspace administrator must connect the [Render metrics stream](https://render.com/docs/metrics-streams#datadog) and [Render log stream](https://docs.datadoghq.com/integrations/render/). The metrics stream requires a Pro workspace or higher. Check service CPU/memory in the Render metrics stream, `source:render` in Logs Explorer, and `env:storedog-render service:storedog-backend` in Trace Explorer.

### Verify a rollout

Complete a purchase, then use the deployment time and environment to check what arrived:

| Signal | What to look for |
| --- | --- |
| Infrastructure | In Metrics Explorer, graph `avg:container.cpu.usage{env:storedog-dev} by {compose_service}` and `avg:container.memory.usage{env:storedog-dev} by {compose_service}`. Look for separate lines for backend, frontend, and database. On Kubernetes, filter by `kube_namespace` and group by `kube_container_name`. |
| Logs | In Logs Explorer, search `env:storedog-dev service:storedog-backend` for the checkout request. Open the linked trace. Other containers have their own service names in the overlay. Postgres streams its JSON log files from the shared volume. |
| APM | In Trace Explorer, search `env:storedog-dev service:storedog-backend @http.url:*checkout/complete*` and follow the request through the NGINX proxy to Rails and its database calls. Visit the storefront home page for Node.js SSR, ads and discounts traces. Sidekiq jobs report as `storedog-worker` and Puppeteer sessions as `storedog-shopper`. Exercise any enabled optional workload separately. |
| Browser RUM | In RUM Explorer, search `env:storedog-dev service:storedog-frontend @type:resource @resource.url_path:*/checkout/complete`. Open a shopper’s request and follow the trace to the backend. |

Replace `storedog-dev` in the queries if you chose another environment. For NGINX access log correlation, enable the [NGINX log pipeline and trace/span remappers](https://docs.datadoghq.com/tracing/trace_collection/proxy_setup/nginx/#step-2-configure-the-log-pipeline-to-parse-the-trace-and-span-ids) in your organization. For logs, APM, and RUM, narrow the results to the new release with the `version` tag where available.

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
