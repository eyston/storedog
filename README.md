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

## Datadog

Use Astra Test (US1). Obtain an Agent API key and create or select a
[Browser RUM application](https://docs.datadoghq.com/real_user_monitoring/browser/setup/).
Export its public application ID as `DD_APPLICATION_ID` and client token as
`DD_CLIENT_TOKEN`. Keep the Agent key out of browser settings and source control.
Next.js builds at container startup, so recreate the frontend when changing these
values. Missing browser credentials disable RUM with a console warning.
RUM samples all sessions with replay off and traces same-origin requests.

### Compose

Export `DD_API_KEY` securely in the shell and run from the repository root.
Substitute `docker-compose.dev.yml` for the development stack.

```sh
docker compose -f docker-compose.yml -f docker-compose.datadog.yml up --build
```

The [Docker Agent](https://docs.datadoghq.com/containers/docker/) uses the
Linux host PID namespace, Docker socket and host mounts. Run only on a trusted
host. Under Colima, host metrics describe the VM. Set `DD_ENV` and `SD_TAG`
to override the local environment and version tags.

### Kubernetes

Build and push the changed images under a fresh `SD_TAG` in your registry.
Provision Secret `datadog-secret` with key `api-key` in the `datadog` namespace
using your secret manager. Install the [Agent](https://docs.datadoghq.com/containers/kubernetes/installation/)
once per cluster, or incorporate the values into the existing release.

```sh
helm repo add datadog https://helm.datadoghq.com
helm repo update datadog
helm upgrade --install datadog datadog/datadog -n datadog -f datadog-values.yaml
```

Restrict [node TCP port 8126](https://docs.datadoghq.com/containers/kubernetes/apm/)
to trusted workload traffic. Export both browser variables before following
the [manifest substitution steps](k8s-manifests/README.md). The environment
tag is `storedog`. Avoid enabling a second tracer through admission injection.

### Verify after rollout

Check Agent status for Docker or kubelet metrics, NGINX and Redis checks, log
collection and APM. Browse products and complete checkout. In Astra Test,
filter by environment and look for host and container metrics, logs for each
`storedog-*` service, frontend and API traces, Sidekiq jobs and
`storedog-browser` views linked to API traces. Exercise optional Python ads
and DBM separately when deployed. Puppeteer and query jobs generate traffic.

The Agent uses explicit container log labels or annotations. Monitored
Postgres runs with stderr logging and per-statement duration logging disabled
to avoid shipping all SQL. This replaces local rotating JSON output, including
in the optional DBM manifest. Labs relying on those files need the original
Postgres arguments. Database-level monitoring is separate.
