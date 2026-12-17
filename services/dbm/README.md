# DBM service

## Description

This service is used for our database monitoring courses, built with Python that uses the SQLAlchemy ORM to connect to a Postgres database. When the service is started, the library Faker is used to generate fake data for the database and in our labs we run a few queries in the background to simulate a load on the database.

> TODO: Add queries from labs to this repo

There is also a user-facing component to this service, which can be seen in the `frontend` service with a specific flag thrown in the `featureFlags.config.json` file. Turning it on will result in a product ticker being displayed in the navbar of the application.

## Database schema

The database schema can be found in the `models.py` file with these models:

### items

| Column | Type | Description |
| --- | --- | --- |
| id | Integer | Primary key |
| description | String | Description of the item |
| order_count | String | Number of times the item has been ordered |
| last_hour_order_count | String | Number of times the item has been ordered in the last hour |
| image_url | String | URL to an image of the item |

### preorder_items

| Column | Type | Description |
| --- | --- | --- |
| id | Integer | Primary key |
| description | String | Description of the item |
| order_count | String | Number of times the item has been ordered |
| last_hour | String | Number of times the item has been ordered in the last hour |
| image_url | String | URL to an image of the item |
| is_preorder | Boolean | Whether or not the item is a preorder item |

## Adding DBM to your project

### Docker Compose

To add this service to your project, add this definition to your docker-compose file:

```yaml
dbm:
  build:
    context: ./services/dbm
  command: ddtrace-run gunicorn --bind dbm:7595 dbm:app # If using any other port besides the default 8282, overriding the CMD is required
  depends_on:
    postgres:
      condition: service_healthy
  environment:
    - POSTGRES_PASSWORD=${POSTGRES_PASSWORD}
    - POSTGRES_USER=${POSTGRES_USER}
    - POSTGRES_HOST=postgres
    - DD_SERVICE=store-dbm
    - DD_ENV=${DD_ENV:-development}
    - DD_AGENT_HOST=datadog-agent
    - DD_TRACE_ENABLED=${DD_TRACE_ENABLED:-false}
  labels:
    com.datadoghq.ad.logs: '[{"source":"python","service":"store-dbm"}]'
  volumes:
    - './services/dbm:/app'
  networks:
    - storedog-network
```

#### Script files

There are two shell script files in the `./scripts` directory. This need to be added to the lab files. Ensure they are executable `chmod +x <filename>`.

These scripts use `psql` to query the database. They can be added as a cron job to continually run on the host. Use the following command to install the required programs.

```bash
apt update
apt install -y postgresql-client cron
```

Add the script to cron:

```bash
echo "* * * * * /root/dbm_query_one.sh > /dev/null 2>&1" |crontab -
(crontab -l;echo "*/2 * * * * /root/dbm_query_two.sh > /dev/null 2>&1") |crontab -
```

### Kubernetes

The manifests under `k8s-manifests` add the optional query workload to the base Storedog deployment.

#### Deploy Storedog with store-dbm

These steps ensure that dependencies are applied first. For example the storage volumes are created before the pods that will use them.

1. Begin by merging the files from `dbm/k8s-manifest` into the main manifests directory. Run the following command at the root of the registry:

```bash
cp -a services/dbm/k8s-manifests/. k8s-manifests/
```


2. Create the `fake-traffic` namespace:

```bash
kubectl create namespace fake-traffic
```

3. Apply secrets for each namespace:

```bash
kubectl apply -n default -f k8s-manifests/storedog-app/secrets/shared-secrets.yaml
kubectl apply -n fake-traffic -f k8s-manifests/storedog-app/secrets/shared-secrets.yaml
```

4. Apply the storage provisioner.

```bash
kubectl apply -R -f k8s-manifests/cluster-setup/
```

5. Deploy Storedog application components based on dependency.

> [!NOTE]
> Applying all manifests at once can cause delays in service start. This command will apply all Storedog manifests in the default namespace.
> 
> ```bash
> for file in k8s-manifests/storedog-app/**/*.yaml; do envsubst < "$file" | kubectl apply -f -; done
> ```

6. Apply ConfigMaps:

```bash
kubectl apply -R -f k8s-manifests/storedog-app/configmaps/
```

7. Apply StatefulSets (Redis and Postgres):

```bash
for file in k8s-manifests/storedog-app/statefulsets/*.yaml; do envsubst < "$file" | kubectl apply -f -; done
```

8. Apply Storedog services:

```bash
for file in k8s-manifests/storedog-app/deployments/*.yaml; do envsubst < "$file" | kubectl apply -f -; done
```

> [!NOTE]
> The `service-proxy` (nginx) pod uses `hostNetwork`, so the UI is available on port 80 of the node where that pod runs. No Ingress resources are applied.

9. Apply the ConfigMap and services to generate fake traffic.

```bash
kubectl apply -f k8s-manifests/storedog-app/configmaps/shared-config.yaml -n fake-traffic
for file in k8s-manifests/fake-traffic/*.yaml; do envsubst '${REGISTRY_URL} ${SD_TAG}' < "$file" | kubectl apply -n fake-traffic -f -; done
```
