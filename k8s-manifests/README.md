# Storedog Kubernetes Deployment

This directory contains all the Kubernetes manifests for deploying the Storedog application.

## Directory Structure

The manifests are split into logical groups and subdirectories as follows:

```
k8s-manifests/
├── cluster-setup/
│   ├── provisioner/
│   └── storage/
└── storedog-app/
    ├── configmaps/
    ├── secrets/
    ├── deployments/
    └── statefulsets/
```

- **`cluster-setup/`**: Manifests for cluster-wide components (storage and provisioner).
- **`storedog-app/`**: All manifests for the Storedog application, organized by resource type (configmaps, secrets, deployments, statefulsets).

## Cluster Prerequisites

This deployment requires a cluster-level storage provisioner to function on a non-cloud or local Kubernetes setup. The manifests are included in the `cluster-setup/` directory.

### Storage

A storage provisioner is required for the PostgreSQL and Redis `StatefulSet`s. This repository includes manifests for the **Rancher Local Path Provisioner** and a default `StorageClass` to use it.

### HTTP access

The `service-proxy` (nginx) `Deployment` uses the pod's `hostNetwork` so it listens on port 80 on the node where the pod is scheduled. Open the app using that node's IP address or hostname (no separate Ingress controller).

## Using a Local Registry

For a standard Kubernetes cluster, you'll need to set up a local registry that your cluster can access:

> [!NOTE]
> This step is only required on worker nodes because they are the ones that pull and run containers.

1. Start a local Docker registry:

```bash
docker run -d -p 5000:5000 --restart=always --name registry registry:2
```

2. Configure worker nodes to trust the insecure registry:

- On each WORKER node only (not needed on control plane), add the following to `/etc/docker/daemon.json`:

```json
{
   "insecure-registries": ["localhost:5000"]
}
```

- Restart Docker on each WORKER node:

```bash
sudo systemctl restart docker
```

3. Build and push **ALL** images to local registry:

```bash
REGISTRY_URL=localhost:5000; find ./services -name Dockerfile | while read dockerfile; do context_dir=$(dirname "$dockerfile"); image_name=$(echo "$context_dir" | sed 's|^\./services/||; s|/|-|g'); full_tag="$REGISTRY_URL/$image_name:latest"; echo "Building $full_tag from $context_dir"; docker build -t "$full_tag" "$context_dir" && docker push "$full_tag"; done
```

> [!IMPORTANT]
> Building and pushing containers to the local registry needs to be done on the worker node.

4. You may want to rebuild one service while testing. It helps to export the `REGISTRY_URL` so you don't need to keep setting it.

```bash
export REGISTRY_URL=localhost:5000
```

```bash
SERVICE_NAME=discounts
docker build -t $REGISTRY_URL/$SERVICE_NAME:latest ./services/$SERVICE_NAME && docker push $REGISTRY_URL/$SERVICE_NAME:latest
```

## Prerequisites

Before deploying, ensure you have the following tools installed:

- **kubectl** (v1.20+ recommended): For interacting with your Kubernetes cluster.
- **docker**: For building and pushing container images.
- **envsubst**: For substituting environment variables in manifest files.

You should also have access to a running Kubernetes cluster (local or cloud) and sufficient permissions to create namespaces, deployments, and cluster-wide resources.

## Environment Variables Reference

The deployment process uses several environment variables to template image locations, tags, and configuration. Below is a summary:

| Variable                      | Description                                 | Example                        |
|-------------------------------|---------------------------------------------|---------------------------------|
| `REGISTRY_URL`                | Container registry base URL                 | `localhost:5000`               |
| `DD_ENV`                      | Datadog environment tag                     | `storedog-dev`                  |
| `SD_TAG`                      | Storedog image tag/version                  | `latest`                       |
| `ENABLE_SSL`                  | Enables TLS on the `service-proxy` (nginx) pod. `true` or `false` | `true`           |

Set these variables in your shell before running the deployment commands. See the deployment steps below for usage examples.

## Deployment Steps

The Storedog manifest files use two variables to set the container registry URL and the version tag. The default is to use the localhost registry and `latest`. Set these environment variables accordingly when using a different registry location and tag version.

**Local registry**:

```bash
export REGISTRY_URL=localhost:5000
export SD_TAG=latest
export DD_ENV=storedog-dev
```

If you publish the images to your own registry, set `REGISTRY_URL` and `SD_TAG` to the location and tag you pushed.

### Set environment variables for Storedog

```bash
export ENABLE_SSL=${ENABLE_SSL:-true}
```

> [!IMPORTANT]
> Always export `ENABLE_SSL` before you run `envsubst` on `storedog-app/deployments/nginx.yaml`. If `ENABLE_SSL` is unset, `envsubst` writes an empty value and the `service-proxy` pod starts with SSL disabled and no error.

### SSL/TLS on the service-proxy

SSL is enabled by default. When `ENABLE_SSL=true`, the `service-proxy` pod needs a certificate and key. It downloads them from GCP instance metadata, which Instruqt provides when the VM has `provision_ssl_certificate: true`. If no certificate is available, the pod exits with an error and goes into `CrashLoopBackOff`. See [SSL/TLS on the service proxy](../README.md#ssltls-on-the-service-proxy) in the root README for the Instruqt `config.yml` example.

To run on a local cluster (for example, kind or minikube) that has no GCP instance metadata, disable SSL in your shell before you run the deploy commands below. You don't need to edit any manifest files:

```bash
export ENABLE_SSL=false
```

To test TLS on a local cluster instead, keep `ENABLE_SSL=true` and mount a certificate and key into the `service-proxy` container at `/etc/nginx/certs/cert.pem` and `/etc/nginx/certs/key.pem`.

### Deploy Cluster Setup and Storedog

The storedog-app definition files contain variables which need to be set before applying them to the cluster. The command below uses `envsubst` to substitute the environment variable in the definition file.

1. **Deploy Cluster Components (one-time setup per cluster):**

Install the storage provisioner.

```bash
kubectl apply -R -f k8s-manifests/cluster-setup/
```

2. **Deploy the Storedog Application:**

The following command creates a `storedog` namespace.

```bash
kubectl create namespace storedog
```

> [!IMPORTANT]
> If you use a different namespace, be sure to change the namespace name in all commands.

3. **Deploy the Storedog Application:**

The following command deploys all application components.

```bash
for file in k8s-manifests/storedog-app/**/*.yaml; do envsubst < "$file" | kubectl apply -n storedog -f -; done
```

   - **Apply manifest changes to one service:**

      While testing, you might change one manifest file. Rather than update all at once, you can apply the change like this.

      ```bash
      envsubst < k8s-manifests/storedog-app/deployments/backend.yaml | kubectl apply -n storedog -f -
      ```

5. **Deploy Puppeteer:**

The following command creates a `fake-traffic` namespace.

```bash
kubectl create namespace fake-traffic
```

6. **Deploy Puppeteer:**

> [!IMPORTANT]
> If you're using a namespace other than `storedog`, you must edit the `STOREDOG_URL` in `puppeteer.yaml`.

The following command sets variables and deploys Puppeteer.

```bash
envsubst < k8s-manifests/fake-traffic/puppeteer.yaml | kubectl apply -f -
```

## Datadog

For an existing cluster Agent installation, merge the [Helm values](./datadog-values.yaml) into its configuration. For a new one, provision a Secret named `datadog-secret` with a key named `api-key` in the Agent namespace through your secret manager, then install the [official chart](https://docs.datadoghq.com/containers/kubernetes/installation/) with the values file. Replace the site if your organization uses another Datadog site.

```sh
helm upgrade --install datadog datadog --repo https://helm.datadoghq.com \
  --namespace monitoring -f k8s-manifests/datadog-values.yaml
```

The Agent collects container metrics and annotated application logs. Tracers send to their local node on TCP 8126. Restrict that port to trusted workloads. PostgreSQL writes rotating JSON files, so its sidecar forwards new records from the existing log volume to stdout.

After creating the application namespaces and before rolling out the workloads, enable the tracers in each namespace that runs Storedog services. Adjust the namespace names to match your deployment.

```sh
for namespace in storedog fake-traffic; do
  kubectl create configmap storedog-observability --namespace "$namespace" \
    --from-literal=DD_TRACE_ENABLED=true --from-literal=DD_LOGS_INJECTION=true \
    --from-literal='node_options=--require dd-trace/init' \
    --from-literal='java_tool_options=-javaagent:/opt/dd-java-agent.jar' \
    --dry-run=client -o yaml | kubectl apply -f -
done
```

For RUM, configure the browser application in the storefront namespace using its public client token. The frontend incorporates these settings during the Next.js build at pod startup.

```sh
kubectl create configmap storedog-browser --namespace storedog \
  --from-literal=NEXT_PUBLIC_DD_RUM_APPLICATION_ID="$DD_RUM_APPLICATION_ID" \
  --from-literal=NEXT_PUBLIC_DD_RUM_CLIENT_TOKEN="$DD_RUM_CLIENT_TOKEN" \
  --from-literal=NEXT_PUBLIC_DD_SITE="${DD_SITE:-datadoghq.com}" \
  --dry-run=client -o yaml | kubectl apply -f -
```

Build the images from this revision, set `REGISTRY_URL`, `SD_TAG` and `DD_ENV`, and deploy through your usual release process. See [Verify a rollout](../README.md#verify-a-rollout) for the checkout and telemetry checks.

## Troubleshooting

- Reset the all Storedog:

> [!NOTE]
> You only need to delete the application's namespace. The cluster components can remain installed.

```bash
kubectl delete namespace storedog
```

- Restart one service:

```bash
kubectl rollout restart deployment -n storedog ads
```

- Check pod status in the namespace:

```bash
kubectl get pods -n storedog
```

- Check pod logs:

```bash
kubectl logs <pod-name> -n storedog
```

- Check service status:

```bash
kubectl get services -n storedog
```

- Check Persistent Volume Claims:

```bash
kubectl get pvc -n storedog
```

*The status should be `Bound`.*

Check the logs for cluster components (if issues persist):

```bash
# Storage Provisioner Logs
kubectl logs -n local-path-storage -l app=local-path-provisioner
```
