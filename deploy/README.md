# Deploy Storedog on GKE

Production runs on the `storedog` GKE Standard cluster in `us-east1-b`. Terraform manages the cluster, VPC, outbound NAT, Artifact Registry, Cloud Build staging bucket and service accounts. One private x86 node runs the store and the browser shopper. The storefront is reachable through its Kubernetes Service. The app currently uses a single replica per service. GKE exports system logs and metrics. Application logs are available with `kubectl logs`.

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

The [deploy workflow](../.github/workflows/deploy.yml) runs on pushes to `main`. GitHub authenticates as `storedog-deploy` through Workload Identity Federation. Cloud Build builds and publishes all seven images with the commit SHA. Releases run one at a time. A build superseded by a newer commit on `main` skips rollout. Follow the Actions run for rollout status and the Cloud Build link for build logs.

For a new cluster, complete the first manual release below to initialize the namespaces and credentials. Then connect kubectl to the cluster and configure its CI permissions and GitHub repository variables once:

```sh
gcloud container clusters get-credentials storedog \
  --project="$PROJECT_ID" --zone=us-east1-b --dns-endpoint
envsubst '${PROJECT_ID}' < deploy/deployer-rbac.yaml | kubectl apply -f -
gh variable set GCP_PROJECT_ID --repo eyston/storedog --body "$PROJECT_ID"
gh variable set GCP_WORKLOAD_IDENTITY_PROVIDER --repo eyston/storedog \
  --body "$(terraform -chdir=deploy/gke output -raw github_workload_identity_provider)"
```

The Terraform configuration grants deployment credentials to this repository's deploy workflow on pushes to `main`. The Kubernetes roles let it update Storedog and the browser shopper. Infrastructure updates still use the Terraform commands above.

## Manual release and initial setup

From a clean checkout of the revision you want to deploy, run the same image build as CI and initialize or update the workloads:

```sh
export SD_TAG=$(git rev-parse HEAD)
./deploy/build.sh && ./deploy/release.sh
```

The release script uses kubectl, envsubst and OpenSSL. It creates the app namespaces and initial database and Rails credentials, applies the [GKE manifests](../k8s-manifests/gke), and waits for the workloads. Subsequent releases reuse the credentials and disks. CI runs it with `--workloads-only` on the initialized cluster.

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
