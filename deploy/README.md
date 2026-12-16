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

## Release the application

From a clean checkout of the revision you want to deploy, build the images in Cloud Build. The seven images use the same Git revision tag. The default namespace storage class provisions the disks.

```sh
export SD_TAG=$(git rev-parse --short=12 HEAD)
gcloud builds submit services \
  --project="$PROJECT_ID" --region=us-east1 \
  --config=deploy/cloudbuild.yaml --substitutions="_TAG=$SD_TAG" \
  --service-account="projects/$PROJECT_ID/serviceAccounts/storedog-build@$PROJECT_ID.iam.gserviceaccount.com" \
  --gcs-source-staging-dir="gs://$PROJECT_ID-storedog-builds/source"
```

After the build succeeds, run `./deploy/release.sh` with `PROJECT_ID` and `SD_TAG` set. The script uses kubectl, envsubst and OpenSSL. It creates the app namespaces and initial database and Rails credentials, applies the [GKE manifests](../k8s-manifests/gke), and waits for the workloads. Subsequent releases reuse the same credentials and disks.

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
