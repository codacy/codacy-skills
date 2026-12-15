# Installing on an existing Kubernetes cluster

The main way to run Codacy Self-hosted: a cluster with several nodes (Amazon EKS, Google GKE, Azure AKS, or any conformant Kubernetes), an external PostgreSQL server, a DNS name with TLS, and as many concurrent analyses as the nodes allow.

## Contents

1. What the cluster needs
2. Notes per platform
3. Ingress controller
4. DNS and TLS
5. PostgreSQL
6. RabbitMQ and object storage
7. `values-codacy.yaml` for a cluster
8. Sizing

## 1. What the cluster needs

`scripts/preflight.sh` checks most of these. `--check-nodes` checks the last two on every node.

| Requirement | Why | How to check |
|---|---|---|
| A current Kubernetes version | The preview is tested on 1.34 (managed) and k3s 1.37; older versions aren't tested | preflight |
| amd64 (x86_64) nodes | The analysis tools' images are amd64 only. Arm nodes can run nothing that analyzes. | preflight |
| A default StorageClass with ReadWriteOnce volumes | The bundled RabbitMQ (8 GB) and object store (40 GB) | preflight |
| The NGINX Ingress Controller | Codacy's routes use regex paths that only it serves (section 3) | preflight |
| Privileged pods in Codacy's namespace | Each analysis worker runs an NFS server (`CAP_SYS_ADMIN`) that the analysis tools' pods mount | preflight `--check-nodes` |
| An NFS client on every node (`mount.nfs`) | The tools' pods mount the worker's NFS share through the node | preflight `--check-nodes` |
| 100 GB of disk per node | Analysis tool images, downloaded the first time each tool runs on that node | Node group settings |
| Outbound HTTPS to Docker Hub and the Git provider | Images, and the repositories to analyze | — |

Two DaemonSets also need access to each node. If the cluster's policies forbid them, change these values in `values-codacy.yaml`:

- **`codacy-tool-seccomp-profile`** runs as root and writes the analysis tools' seccomp profile into the kubelet's folder. If that's forbidden, set `toolSeccompProfile.install: false` and put the chart's `files/seccomp/tool-profile.json` at `<kubelet root>/seccomp/profiles/tool-profile.json` on every node yourself. Where the kubelet keeps its files elsewhere than `/var/lib/kubelet`, set `toolSeccompProfile.kubeletRootDir`.
- **`codacy-fluent-bit`** reads `/var/log` through a read-only hostPath, to keep every pod's logs for support bundles. Where that's forbidden, set `logging.capture.enabled: false`. Support bundles then read only live logs.

## 2. Notes per platform

Check these against the platform's current documentation, and run the preflight with `--check-nodes` either way.

- **Amazon EKS:** use managed node groups with an x86_64 Amazon Linux or Ubuntu AMI, not Fargate, which forbids privileged pods and hostPath. Dynamic volumes need the Amazon EBS CSI driver add-on and a default StorageClass (for example `gp3`). The NGINX Ingress Controller's Service gets an AWS load balancer; to keep it internal, uncomment the annotation in the chart's `values-files/values-nginx.yaml`.
- **Google GKE:** use a Standard cluster. Autopilot forbids privileged pods. Ubuntu node images have an NFS client; for Container-Optimized OS, confirm that the node can mount NFS.
- **Azure AKS:** Ubuntu node pools have an NFS client. The default StorageClass (`managed-csi`) works for the bundled volumes.
- **Other clusters (kubeadm, Rancher, OpenShift and others):** OpenShift needs a SecurityContextConstraints that allows privileged pods for Codacy's service accounts. Elsewhere, Pod Security Admission or a policy engine (Kyverno, Gatekeeper) must allow privileged pods in Codacy's namespace.

## 3. Ingress controller

The chart routes requests to the website, the API and the app with regex paths, which only the [NGINX Ingress Controller](https://github.com/kubernetes/ingress-nginx) (ingress-nginx) serves today. Tell the user two things:

- **It can run next to the cluster's own controller.** Codacy's Ingress uses the class `nginx`, so the cluster can keep Traefik, an ALB controller or Gateway API for everything else.
- **The Kubernetes project retired ingress-nginx in March 2026**, so it gets no more security fixes. A later version of the chart will route internally and work with any controller. Until then, ingress-nginx is required. Some security teams will want to know this before the install.

If the cluster has no ingress-nginx, install it with the chart's values file, pinned to the version tested:

```bash
cd ~/codacy
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update
helm upgrade --install nginx-ingress ingress-nginx/ingress-nginx --version 4.15.1 \
  --namespace ingress-nginx --create-namespace --values chart/values-files/values-nginx.yaml
kubectl get service -n ingress-nginx nginx-ingress-ingress-nginx-controller   # wait for EXTERNAL-IP
```

## 4. DNS and TLS

Point the hostname at the ingress controller's external address: an A record for an IP address, or a CNAME for a load balancer's hostname. Check it with `getent hosts codacy.example.com` (or `dig`) before installing, because the Git provider's login sends the browser back to that name.

Use `https://` in `global.codacy.url` and `backendUrl` whenever TLS is set up. Codacy builds its links, login callbacks and cookies from that URL, so it must be exactly what users type.

Pick one way to get the certificate:

- **An existing certificate.** Create a TLS Secret and reference it in `values-codacy.yaml` (`codacy-ingress.ingress.tls`):

  ```bash
  kubectl create secret tls codacy-tls --namespace codacy --cert=codacy.crt --key=codacy.key
  ```

- **cert-manager with Let's Encrypt.** If cert-manager is installed, create a ClusterIssuer, and add its annotation to the Ingress. cert-manager then creates the `codacy-tls` Secret:

  ```yaml
  apiVersion: cert-manager.io/v1
  kind: ClusterIssuer
  metadata:
    name: letsencrypt
  spec:
    acme:
      server: https://acme-v02.api.letsencrypt.org/directory
      email: admin@example.com   # the user's address, for expiry notices
      privateKeySecretRef:
        name: letsencrypt-account
      solvers:
        - http01:
            ingress:
              ingressClassName: nginx
  ```

  In `values-codacy.yaml`, add `cert-manager.io/cluster-issuer: letsencrypt` under `codacy-ingress.ingress.annotations`, next to the TLS block. The chart's own `values-files/issuer-letsencrypt.yaml` uses an API version that current cert-manager no longer serves: use the one above.

- **TLS ends before the cluster** (a load balancer with its own certificate). Leave out the TLS block, but still use `https://` in the URLs.

## 5. PostgreSQL

Production installs need two PostgreSQL servers, ideally managed (Amazon RDS, Google Cloud SQL, Azure Database for PostgreSQL). The preview is tested with PostgreSQL 16 and 17. Size the main one at 4 vCPUs, 8 GB of memory, 500 GB of storage and 300 connections at least.

The user, or their database administrator, prepares the servers. Give them these steps, and don't connect to their database without asking.

**On the main server**, as an admin user, create the user and the 7 core databases:

```sql
CREATE USER codacy WITH PASSWORD '...';     -- a strong password, kept for values-codacy.yaml
ALTER ROLE codacy WITH CREATEDB;            -- the chart creates the other databases with it
CREATE DATABASE accounts WITH OWNER=codacy;
CREATE DATABASE analysis WITH OWNER=codacy;
CREATE DATABASE results WITH OWNER=codacy;
CREATE DATABASE metrics WITH OWNER=codacy;
CREATE DATABASE filestore WITH OWNER=codacy;
CREATE DATABASE jobs WITH OWNER=codacy;
CREATE DATABASE listener WITH OWNER=codacy;
```

- **The chart creates the other databases.** Before the install and before each upgrade, a job creates the newer services' databases as `codacy` when they're missing: `seat`, `metricsaggregation`, `itemsdb`, `dependenciesdb`, `activeanalysisconfigdb`, `aiinventory`, `outboundhooks`, `codacytoolsdb`, and `coveragedb` on the second server. Without `CREATEDB`, the job stops and names each missing database: create them with `OWNER=codacy`.
- **Ownership matters.** `codacy` must own every database. On PostgreSQL 15 and later the migrations otherwise fail with `permission denied for schema public`. To fix one: `ALTER DATABASE <name> OWNER TO codacy;`.
- **pg_cron and pg_partman.** metrics-aggregation partitions its tables with `pg_partman` and maintains them with `pg_cron` jobs. Load `pg_cron` at start, give it `metricsaggregation` for its jobs, and run them in background workers:

  ```text
  shared_preload_libraries = 'pg_cron'
  cron.database_name = 'metricsaggregation'
  cron.use_background_workers = on
  max_worker_processes = 20
  ```

  - **Why background workers:** otherwise `pg_cron` logs in over `localhost` as `codacy` for every job. On a server that asks for a password there, every job fails, with only `connection failed` in `cron.job_run_details`, and nothing else shows it. Trusting `codacy` on `127.0.0.1` and `::1` in `pg_hba.conf` also works.
  - **Who creates the extensions:** the migrations, as `codacy`. `pg_partman` only needs `codacy` to own the database, but only a superuser can create `pg_cron`. On a server the user runs themselves, make `codacy` a superuser (`ALTER ROLE codacy SUPERUSER;`); on Amazon RDS, grant it `rds_superuser`. On a managed service, the settings above are parameters (an RDS parameter group, Cloud SQL flags, Azure server parameters), and the extensions may need allowing first.
  - **Known limits in the preview.** Don't create `pg_cron` beforehand as an admin: the migration that creates it then fails. A `pg_partman` newer than 5.2.4 also fails one migration, and distribution packages are usually newer, so 5.2.4 may need building from source. Tell the user before they pick a server version.
  - **The jobs the migrations schedule,** so the administrator knows they exist. In `metricsaggregation`: a cleanup of `day_zero_process` every hour, `partman.run_maintenance_proc()` every 6 hours, and `drop_detached_partitions()` daily at 04:00. In `coveragedb`: `partman.run_maintenance_proc()` daily, and a cleanup of `reports_manager.final_notification` every 10 minutes. SKILL.md step 9 checks that they ran.

**On the second server**, for coverage: the same user, with `CREATEDB`, and the same settings and extensions, except `cron.database_name = 'coveragedb'`. The chart creates the `coveragedb` database. It needs a server of its own because `pg_cron` runs its jobs in one database per server.

Check that the cluster reaches both servers before installing, for example from a throwaway pod:

```bash
kubectl run pg-check -n codacy --rm -i --restart=Never --image=postgres:17-alpine -- \
  pg_isready -h <db host> -p 5432
```

## 6. RabbitMQ and object storage

Both are bundled and on by default, each with a volume of its own. `new-values-secrets.sh` gives both random credentials.

- **RabbitMQ.** The bundled broker is RabbitMQ 4.2, with the delayed message exchange plugin that Codacy's services need. To use another broker, set `global.rabbitmq.create: false`, plus `host`, `port`, `rabbitmqUsername` and `rabbitmqPassword` under `global.rabbitmq`. Your own broker needs the delayed message exchange plugin for its version. On RabbitMQ 4.2, it also needs the feature flag `khepri_db` off: with it on, delayed messages are dropped.
- **Object storage.** The bundled [RustFS](https://rustfs.com/) (S3-compatible, 40 GB by default) keeps analysis data, logs and support bundles. It's the only object store tested with the preview.

## 7. `values-codacy.yaml` for a cluster

Write this to `~/codacy/values-codacy.yaml`, with the user's values, and `chmod 600` it. YAML anchors (`&db`, `<<: *db`) avoid repeating the database settings. Helm accepts them.

```yaml
global:
  codacy:
    url: https://codacy.example.com
    backendUrl: https://codacy.example.com
    license: "the license Codacy gave you"            # required: without a valid license, nothing is analyzed
    licensePublicKey: "the public key Codacy gave you"
  workerManager:
    workers:
      config:
        dedicatedMax: 4      # analyses at once; each reserves about 5 vCPUs and 13 GB (section 8)
  defaultdb: &db
    create: false
    host: db.example.internal
    service:
      port: 5432
    postgresqlUsername: codacy
    postgresqlPassword: "..."
    postgresqlDatabase: accounts
  analysisdb: { <<: *db, postgresqlDatabase: analysis }
  resultsdb: { <<: *db, postgresqlDatabase: results }
  metricsdb: { <<: *db, postgresqlDatabase: metrics }
  filestoredb: { <<: *db, postgresqlDatabase: filestore }
  jobsdb: { <<: *db, postgresqlDatabase: jobs }
  # coverage-service's database, on the second server
  coveragedb:
    host: coverage-db.example.internal
    service:
      port: 5432
    postgresqlUsername: codacy
    postgresqlPassword: "..."
    postgresqlDatabase: coveragedb
listener:
  listenerdb: { <<: *db, postgresqlDatabase: listener }
codacy-ingress:
  ingress:
    hostname:
      app: codacy.example.com
      api: codacy.example.com
    # annotations:
    #   cert-manager.io/cluster-issuer: letsencrypt   # with cert-manager only
    tls:
      secretName: codacy-tls
      hosts:
        - host: codacy.example.com
```

- **New services' databases.** seat, metricsaggregation, itemsdb, dependenciesdb, activeanalysisconfigdb, aiinventory and codacytoolsdb use `defaultdb`'s server and credentials. To move one elsewhere, set its own block under `global` (for example `seatdb`).
- **The base file.** `chart/codacy/values-production.yaml` is the base for a cluster: 2 replicas of each service. This template overrides all of its placeholders; step 6's render check confirms it.

## 8. Sizing

What Kubernetes reserves (requests), not typical use:

| Installation | Replicas | Analyses at once (`dedicatedMax`) | Platform | Analysis | Total |
|---|---|---|---|---|---|
| Small | 1 | 2 | 4 vCPUs, 10 GB | 10 vCPUs, 26 GB | 14 vCPUs, 36 GB |
| Medium (`values-production.yaml`) | 2 | 4 | 6 vCPUs, 16 GB | 20 vCPUs, 52 GB | 26 vCPUs, 68 GB |
| Large | 2+ | 10+ | 6+ vCPUs, 16+ GB | 50+ vCPUs, 130+ GB | 56+ vCPUs, 146+ GB |

- **Per analysis:** one worker pod with its NFS server, and up to 4 analysis tool pods at once. Each tool reserves 1 vCPU and 3 GB, up to 6 GB for the largest. A tool pod waits until a node has that much free, so a full cluster makes analyses slower, not failed.
- **Per organization:** one organization uses at most a third of the concurrent analyses (at least one), so that others get their turn.
- **Scaling:** with a cluster autoscaler, the tool pods that wait for room bring new nodes. Set `dedicatedMax` to what the largest expected node count can hold.
