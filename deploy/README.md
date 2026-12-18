# Deploy Storedog on GKE

Production runs on the `storedog` GKE Standard cluster in `us-east1-b`. Terraform manages the cluster, VPC, outbound NAT, Artifact Registry, Cloud Build staging bucket and service accounts. One private x86 node runs the store and the browser shopper. The storefront is reachable through its Kubernetes Service. The app currently uses a single replica per service. GKE exports system logs and metrics. For Datadog deployment credentials and verification, see [Monitor with Datadog](#monitor-with-datadog). Application logs are also available with `kubectl logs`.

## Provision or update the infrastructure

You need the Google Cloud CLI with the kubectl and GKE auth plugin components, Terraform, and an existing GCS bucket for Terraform state. Supply your deployment project and state bucket.

```sh
export PROJECT_ID=<gcp-project-id>
export STATE_BUCKET=<terraform-state-bucket>
export TF_VAR_project_id="$PROJECT_ID"
gcloud auth application-default login
terraform -chdir=deploy/gke init -backend-config="bucket=$STATE_BUCKET"
terraform -chdir=deploy/gke plan -out=release.tfplan
terraform -chdir=deploy/gke apply release.tfplan
```

## Deployments from GitHub

The [deploy workflow](../.github/workflows/deploy.yml) runs on pushes to `main` or on demand for `main`. GitHub signs in as `storedog-deploy` through Workload Identity Federation. Cloud Build publishes seven images tagged with the commit SHA. Releases run one at a time and a superseded revision skips rollout.

**From an empty cluster**, apply `deploy/gke` as above, then apply the [monitoring and cluster bootstrap stack](#monitor-with-datadog) and supply the Datadog credentials. Terraform creates the namespaces and CI permissions. On the first release, the workflow generates random database and Rails credentials. It reuses them on subsequent releases.

Set the GitHub repository variables for the target project and start the release:

```sh
gh variable set GCP_PROJECT_ID --repo eyston/storedog --body "$PROJECT_ID"
gh variable set GCP_WORKLOAD_IDENTITY_PROVIDER --repo eyston/storedog \
  --body "$(terraform -chdir=deploy/gke output -raw github_workload_identity_provider)"
gh workflow run deploy.yml --repo eyston/storedog --ref main
```

The workflow waits for the Agents and app workloads and checks the Postgres monitoring login. For a newly created public endpoint, finish [IAP and DNS](#publish-the-storefront-with-iap) after this release creates the GKE network endpoint group.

To use kubectl interactively and verify a purchase:

```sh
gcloud container clusters get-credentials storedog \
  --project="$PROJECT_ID" --zone=us-east1-b --dns-endpoint
kubectl -n storedog get pods,pvc
kubectl -n fake-traffic logs -f deployment/puppeteer
```

A shopper logs `Checkout complete` after confirming an order.

## Publish the storefront with IAP

After the application release, GKE registers the Nginx pods in the `storedog-http` network endpoint group. The HTTPS load balancer has a separate Terraform state so you can provision it after that group exists. Set `TF_VAR_workspace_domain` to the Google Workspace domain authorized to use the store.

```sh
kubectl -n storedog wait service/service-proxy \
  --for='jsonpath={.metadata.annotations.cloud\.google\.com/neg-status}' --timeout=5m
terraform -chdir=deploy/iap init -backend-config="bucket=$STATE_BUCKET"
terraform -chdir=deploy/iap plan -out=ingress.tfplan
terraform -chdir=deploy/iap apply ingress.tfplan
terraform -chdir=deploy/iap output -raw ipv4_address
```

In Cloudflare, set the `storedog` A record in `eyston.net` to the output address and choose **DNS only**. The hostname should resolve only to that IPv4 address. Google provisions the TLS certificate after DNS points to the load balancer. Once the certificate is active, visiting `https://storedog.eyston.net/products` in a signed-out browser should lead to Google sign-in. Sign in with an authorized account to verify the catalog.

## Monitor with Datadog

Every production release reads the latest API key from Secret Manager, validates it with Datadog US1, applies the Agent configuration and waits for the Node and Cluster Agents. It applies the browser settings before rolling out the frontend, then creates or updates the read-only Postgres monitoring login and tests it against the database. A failure in any of these steps fails the deploy.

**Before the first monitored release**, apply the [monitoring Terraform stack](./datadog/main.tf) against the provisioned cluster. It installs the pinned Datadog Operator, creates the Secret Manager secret and configures the namespaces and deploy permissions. It adopts the existing app namespaces and roles when upgrading an initialized cluster. Use the same state bucket and project as the GKE stack and put `gke-gcloud-auth-plugin` on your PATH.

```sh
terraform -chdir=deploy/datadog init -backend-config="bucket=$STATE_BUCKET"
terraform -chdir=deploy/datadog plan -out=monitoring.tfplan
terraform -chdir=deploy/datadog apply monitoring.tfplan
```

Add the target org's Agent API key directly to Secret Manager. This example reads the value from 1Password over stdin. Set the two GitHub Actions repository variables from the target browser RUM application. Both browser values are public in the storefront bundle.

```sh
set -o pipefail
op read --no-newline 'op://Vault/Storedog/Datadog API key' |
  gcloud secrets versions add storedog-datadog-api-key --project="$PROJECT_ID" --data-file=-
gh variable set DD_RUM_APPLICATION_ID --repo eyston/storedog
gh variable set DD_RUM_CLIENT_TOKEN --repo eyston/storedog
```

For key rotation, add a new version to the same secret and rerun the deploy for the current `main` SHA. Wait for both Agent rollouts and verify delivery before revoking the old key. Changing either browser variable takes effect on the next deploy, including a rerun of the same revision.

**Verify in Datadog** under shopper traffic. Look for container CPU on the `storedog` cluster, service logs and APM requests under `env:production`, Postgres integration metrics, and browser sessions in the Storedog RUM application. Pod readiness and an accepted API key alone do not prove intake. For Agent diagnostics, run `kubectl -n datadog exec daemonset/datadog-agent -c agent -- agent status`.

[Datadog Kubernetes installation](https://docs.datadoghq.com/containers/kubernetes/installation/) · [Postgres integration](https://docs.datadoghq.com/integrations/postgres/)

### Connect the GCP project to Datadog

The [cloud integration stack](./gcp-integration/main.tf) collects project resource inventory and Google Cloud metrics, including request counts and backend latency for the HTTPS load balancer. Apply it after `deploy/gke`. It uses the existing state bucket, a dedicated Google service account, and Datadog service account impersonation.

With Google application-default credentials and a named `pup` session for the target Datadog org, run:

```sh
export DD_ORG="YOUR_PUP_SESSION" DD_ORG_UUID="YOUR_DATADOG_ORG_UUID" DD_USE_PUP=true
export TF_VAR_project_id="$PROJECT_ID"
terraform -chdir=deploy/gcp-integration init -backend-config="bucket=$STATE_BUCKET"
terraform -chdir=deploy/gcp-integration plan -out=integration.tfplan
terraform -chdir=deploy/gcp-integration apply integration.tfplan
```

The Datadog permissions are `gcp_configuration_read` to read accounts, `gcp_configurations_manage` to register the account, and `gcp_configuration_edit` to create a Datadog principal. Verify the monitoring account with `GET /api/v2/integration/gcp/accounts`, then look for `gcp.loadbalancing.https.request_count{project_id:YOUR_PROJECT_ID}` as traffic reaches the public load balancer.

[Google Cloud integration](https://docs.datadoghq.com/integrations/google-cloud-platform/) · [Datadog Terraform provider](https://registry.terraform.io/providers/DataDog/datadog/latest/docs/resources/integration_gcp_sts)

### Manage the storefront alerts and public sign-in check

The [observability stack](./observability/main.tf) counts NGINX access logs by HTTP status and alerts on elevated 4xx and 5xx responses. Two external tests run every 15 minutes. The signed-out test checks the redirect to Google sign-in. The [authenticated test](./observability/catalog.tf) signs a five-minute JWT, requests `/products` through IAP, and checks for HTTP 200 and a product link in the HTML.

Apply the IAP stack first. For a new org, provision a Google signing key for its `storedog-catalog-probe` service account. Transfer the PEM private key directly into an obfuscated Synthetics global variable named `STOREDOG_CATALOG_IAP_SIGNING_KEY`. Tag the variable `gcp_key_id:<Google key ID>`. Terraform reads the variable ID and tag; the private key stays outside Terraform. Creating the variable through OAuth needs `synthetics_global_variable_write`, and planning the stack needs `synthetics_global_variable_read`.

Use the same Datadog provider credentials, project ID, and GCS bucket as the cloud integration above. The stack has its own state prefix.

```sh
terraform -chdir=deploy/observability init -backend-config="bucket=$STATE_BUCKET"
terraform -chdir=deploy/observability plan -out=observability.tfplan
terraform -chdir=deploy/observability apply observability.tfplan
```

To rotate the signing key, replace the obfuscated value and its key-ID tag together, apply this stack, and verify a successful catalog test before revoking the old Google key.

Astra's existing resources are already in state. When adopting these checks in another org that has the automatic NGINX pack, import its existing 4xx and 5xx monitor IDs before applying to keep their links and avoid duplicates.
