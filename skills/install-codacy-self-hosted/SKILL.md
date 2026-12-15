---
name: install-codacy-self-hosted
description: Installs Codacy Self-hosted, Codacy's Helm chart for Kubernetes, on an existing cluster such as Amazon EKS, Google GKE or Azure AKS, or on a single Linux machine with k3s or MicroK8s. Checks the cluster, the Docker Hub credentials and the license, generates the secrets and Helm values, installs the chart, connects GitHub, and verifies that analyses run. Use whenever the user wants to install, deploy, set up, evaluate or try Codacy Self-hosted or Codacy on-premises, run Codacy on their own Kubernetes cluster or server, prepare a cluster or PostgreSQL for Codacy, or fix a Codacy Self-hosted install that doesn't start, can't pull its images, or won't log in.
license: MIT
metadata:
  author: Codacy
  version: 0.3.0
---

# Install Codacy Self-hosted

> **Glossary:** See [glossary.md](../../references/glossary.md) for shared definitions of Codacy concepts.

This skill installs Codacy Self-hosted with its Helm chart and leaves the user with a working instance: users log in with their Git provider, repositories are added, and analyses run.

Codacy Self-hosted is built for a Kubernetes cluster with several nodes and an external PostgreSQL server, analyzing many commits at once. A single machine with k3s or MicroK8s also works, for evaluation or a small team.

> **Preview.** This skill installs the next version of Codacy Self-hosted, from the `sh-vnext` branch of [codacy/chart](https://github.com/codacy/chart/tree/sh-vnext), before its release. Its guide is on the `sh/vnext-install-guide` branch of [codacy/docs](https://github.com/codacy/docs/tree/sh/vnext-install-guide/docs/chart). To upgrade an existing 17.x installation, follow the upgrade guide there instead: this skill covers new installations only.

Commands below call this skill's scripts as `<skill-dir>/scripts/...`, where `<skill-dir>` is this skill's folder. Run them with `bash` from the user's working folder.

## Ground rules

These keep the user's data and credentials safe. Explain them to the user when they come up.

- **Never ask for a password, token or private key in the chat, and never print one.** Give the user a command that prompts for it without echoing (`read -rsp`) and let them run it in their terminal. Scripts in this skill print names, never values.
- **Your own checks must not print secrets either.** A rendered chart, a Secret, a values file and a pod's environment all hold them, so never show them, not even a few lines through `grep`, and never write them to a file others can read. Check them with commands that print counts, names or keys (`grep -c`, `jsonpath='{.data}'` keys). If a secret reaches the screen anyway, tell the user and have them rotate it.
- **Confirm before anything that changes a machine or a cluster**: installing k3s or MicroK8s, installing a controller, creating a namespace, `helm upgrade --install`, deleting pods. Show the command and say what it changes. Read-only checks need no confirmation.
- **Generate `values-secrets.yaml` once and never again.** Codacy encrypts data with its keys, so new keys make the existing data unreadable. Tell the user to back the file up somewhere safe.
- **Keep the user's settings out of the chart's folder**, so that downloading a newer chart doesn't overwrite them. Work in one folder, `~/codacy` unless the user prefers another.
- **The bundled PostgreSQL is for evaluation and tests only.** Production installs use an external PostgreSQL server.

## Workflow

```
Codacy Self-hosted installation:
- [ ] Step 1: Choose the target and gather what the install needs
- [ ] Step 2: Prepare the platform
- [ ] Step 3: Check the cluster
- [ ] Step 4: Download the chart
- [ ] Step 5: Add the Docker Hub credentials and check them
- [ ] Step 6: Write the settings files
- [ ] Step 7: Install Codacy
- [ ] Step 8: Connect the Git provider
- [ ] Step 9: Verify, and hand over
```

### Step 1: Choose the target and gather what the install needs

Ask which of these the user has, then read the matching reference before going further:

| Target | When | Reference |
|---|---|---|
| **An existing Kubernetes cluster** (EKS, GKE, AKS, or any other) | Production, or any install for a team | [references/cluster.md](references/cluster.md) |
| **One Linux machine with k3s** | Evaluation, tests, a small team | [references/k3s.md](references/k3s.md) |
| **One Linux machine with MicroK8s** | The same, where the user prefers MicroK8s | [references/microk8s.md](references/microk8s.md) |

Then gather these, and say which ones are missing before starting:

| Item | Needed for | Notes |
|---|---|---|
| Docker Hub credentials from Codacy | Every install | Codacy gives them with the license. Some images are private. |
| The Codacy license and its public key | Every install | Codacy gives both. Without a valid license users can log in, but Codacy analyzes nothing: no commits, pull requests or nightly scans. Licenses of Codacy Self-hosted 17 and earlier don't work. |
| A hostname for Codacy | Every install | A DNS name pointing at the ingress. For a quick evaluation on one machine, a `nip.io` name works without DNS (k3s reference). |
| TLS | Production | A certificate for the hostname, or cert-manager. Plain `http://` is fine for evaluation. |
| PostgreSQL | Production | Two servers: one for most databases, a second one for coverage. See the cluster reference. |
| A Git provider | Logging in | GitHub, GitHub Enterprise, GitLab, GitLab Enterprise, Bitbucket Cloud or Bitbucket Server. See [references/git-providers.md](references/git-providers.md). |
| Concurrent analyses | Sizing | Each analysis reserves about 5 vCPUs and 13 GB while it runs. |

### Step 2: Prepare the platform

Follow the platform reference from step 1. For a cluster, that covers the ingress controller, TLS, PostgreSQL and the node requirements. For one machine, it installs k3s or MicroK8s and the ingress controller.

### Step 3: Check the cluster

Run the preflight script from the machine that will run Helm:

```bash
bash <skill-dir>/scripts/preflight.sh --namespace codacy
```

It checks the tools on this machine (kubectl, Helm 3.19 or later, git, openssl, curl), the nodes' architecture and size, the default StorageClass, the ingress controller, and the namespace's Pod Security level. Fix every `FAIL` before going on; explain each `WARN` to the user.

Once the namespace exists (step 5), run it again with `--check-nodes`. That starts one short-lived privileged pod per node to check that privileged pods are allowed and that each node has an NFS client. Ask before running it: it creates pods in the namespace, and deletes them afterwards.

### Step 4: Download the chart

```bash
mkdir -p ~/codacy && cd ~/codacy
git clone --branch sh-vnext --depth 1 https://github.com/codacy/chart.git
helm dependency update chart/codacy
```

`helm dependency update` downloads about 20 charts. It needs outbound HTTPS to `charts.codacy.com`, `charts.rustfs.com` and `raw.githubusercontent.com`. If it fails with an error about a missing repository, check the Helm version (3.19 or later).

### Step 5: Add the Docker Hub credentials and check them

Ask before creating the namespace. Then give the user this block to paste into their terminal. The braces make the shell read the whole block before running it, so the prompts wait for their answers:

```bash
{
kubectl create namespace codacy
read -rp  "Docker Hub username from Codacy: " DOCKER_USER
read -rsp "Docker Hub password or token: " DOCKER_PASS; echo
kubectl create secret docker-registry docker-credentials --namespace codacy \
  --docker-username="$DOCKER_USER" --docker-password="$DOCKER_PASS"
unset DOCKER_PASS
}
```

Keep the Secret's name, `docker-credentials`: Codacy's analysis workers and tools always pull with a Secret of that name.

On a cluster that enforces Pod Security, label the namespace too, because the analysis workers run privileged pods:

```bash
kubectl label namespace codacy pod-security.kubernetes.io/enforce=privileged --overwrite
```

The access check comes after step 6, because it reads the image list from the rendered chart.

### Step 6: Write the settings files

The settings live in a few files in `~/codacy`, applied in this order. Later files override earlier ones:

| File | Holds | Written by |
|---|---|---|
| Base sizing: `chart/codacy/values-production.yaml` (cluster), or `chart/codacy/values-size-small.yaml` (one machine) | Replicas and resources | The chart |
| `chart/codacy/values-microk8s.yaml` | MicroK8s only, after the base | The chart |
| `values-secrets.yaml` | Encryption keys, internal passwords | `scripts/new-values-secrets.sh`, once |
| `values-codacy.yaml` | Address, ingress, TLS, databases, license and its public key, analyses at once | You, from the platform reference's template |
| `values-github.yaml` (or another provider's) | The Git provider | Step 8 |

1.  Generate the secrets. Add `--bundled-postgres` only for an evaluation install without an external PostgreSQL:

    ```bash
    cd ~/codacy && bash <skill-dir>/scripts/new-values-secrets.sh
    ```

    Besides the encryption keys, it sets random credentials for the bundled RabbitMQ and object store, whose chart defaults are public placeholders.

2.  Write `values-codacy.yaml` from the template in the platform reference. It holds database passwords, so make it readable only by the user: `chmod 600 values-codacy.yaml`.

3.  Write `upgrade.sh`, the one command that installs and upgrades Codacy with these files. Adjust the base sizing line to the target:

    ```bash
    cat > ~/codacy/upgrade.sh <<'EOF'
    #!/bin/bash
    # Installs or upgrades Codacy with the values files in this folder
    set -euo pipefail
    cd "$(dirname "$0")"
    files=(--values chart/codacy/values-production.yaml)   # one machine: chart/codacy/values-size-small.yaml
    files+=(--values values-secrets.yaml --values values-codacy.yaml)
    for f in values-github.yaml values-github-enterprise.yaml values-gitlab.yaml values-bitbucket.yaml; do
      if [ -e "$f" ]; then files+=(--values "$f"); fi
    done
    helm upgrade --install codacy chart/codacy --namespace codacy --timeout 20m "${files[@]}" "$@"
    EOF
    chmod +x ~/codacy/upgrade.sh
    ```

4.  Check the settings before installing. Render the chart with the same files as `upgrade.sh`, and confirm that no template placeholder is left. The commands below use a cluster's base file; on one machine, use the same base file as `upgrade.sh` there too:

    ```bash
    cd ~/codacy
    render=(helm template codacy chart/codacy --namespace codacy --values chart/codacy/values-production.yaml
            --values values-secrets.yaml --values values-codacy.yaml)
    "${render[@]}" > /dev/null && echo "renders"
    "${render[@]}" | grep -c '<---'   # must print 0
    ```

    The render holds every secret, so it goes straight into `grep` and never to a file or the screen. A placeholder left means a setting in the base file that `values-codacy.yaml` doesn't override yet. The render fails on purpose when a required setting is missing (for example, coverage's database), and its message names it.

5.  Check that the Docker Hub account can pull every private image, with the same files:

    ```bash
    bash <skill-dir>/scripts/check-image-access.sh codacy chart/codacy --values chart/codacy/values-production.yaml \
      --values values-secrets.yaml --values values-codacy.yaml
    ```

    Every line must say `ok`. A `NO PULL` line names a repository the account can't pull: stop, and ask Codacy to give the account access. Installing anyway leaves pods stuck pulling, and the services that depend on them crash.

6.  Check the license with the same files. The script reads it from the chart's render, as the install will, checks its signature against `licensePublicKey` (it needs OpenSSL 3 or later), and prints its customer, seats, features and the date when analysis stops. It never prints the license:

    ```bash
    bash <skill-dir>/scripts/check-license.sh chart/codacy --values chart/codacy/values-production.yaml \
      --values values-secrets.yaml --values values-codacy.yaml
    ```

    It must end with `VALID`. `EXPIRED, IN GRACE DAYS` still analyzes, until the date it prints: tell the user to ask Codacy for a new license. `NOT VALID` says why (no license, a placeholder, a license from version 17 or earlier, a signature that doesn't match the key, or an expired license): stop, and ask the user for the license and public key that Codacy gave them. Installing anyway works, but no analysis runs.

### Step 7: Install Codacy

Ask before running it:

```bash
cd ~/codacy && ./upgrade.sh
kubectl get pods -n codacy --watch    # until every pod is Running or Completed
```

What to expect:

- **Time.** The first install downloads every image: about 10 minutes on a good connection, more on a slow one.
- **Restarts are normal at first.** The Java services restart a few times until PostgreSQL and RabbitMQ are up.
- **`pull QPS exceeded` is normal at first, on one machine.** The kubelet pulls at most 5 images a second, in bursts of 10, and the first install asks for about 30. It isn't a credentials problem, and the pods start on a later retry.
- **Helm's time limit.** If Helm stops at its 20-minute limit, check the pods (see [references/troubleshooting.md](references/troubleshooting.md)) and run `./upgrade.sh` again. It's safe to repeat.
- **The listener.** No `codacy-listener-*` pod appears until a Git provider is enabled in step 8.

Then check that Codacy answers at its address, which must print `200`:

```bash
curl -s -o /dev/null -w '%{http_code}\n' https://codacy.example.com/login
```

### Step 8: Connect the Git provider

Follow [references/git-providers.md](references/git-providers.md). For GitHub and GitHub Enterprise, `scripts/github-app-values.sh` writes the values file from the App ID and private key. It asks GitHub for the App's name and Client ID, so those can't be mistyped. Then run `./upgrade.sh` again, and wait for the provider's listener pod (for example, `codacy-listener-gh`) to be Running.

### Step 9: Verify, and hand over

1.  Open Codacy's address in a browser, typing the scheme (`https://` or `http://`) that `values-codacy.yaml` uses, and log in with the Git provider. The first account on a new instance becomes its administrator.
2.  Add an organization and a repository. That starts the first analysis.
3.  Within a minute, a `worker-` pod must appear: `kubectl get pods -n codacy | grep worker-`. If none does, check first that worker-manager isn't waiting for a license: `kubectl logs -n codacy deploy/codacy-worker-manager --since=30m | grep 'Analysis is paused'` must print nothing. Then see "A repository was added, but nothing is analyzed" in the troubleshooting reference.
4.  The first analysis downloads each analysis tool's image the first time the tool runs, so it's slower than later ones.
    When it ends, the repository list shows the repository's grade. Check also that the engine's and portal's RabbitMQ queues are bound: both lines must show a count above 0.

    ```bash
    kubectl exec -n codacy codacy-rabbitmq-0 -- rabbitmqctl -q list_bindings source_name destination_name \
      | awk -F'\t' '$1 != "" && ($2 == "codacy-engine" || $2 == "portal") { print $2 }' | sort | uniq -c
    ```

    Every queue also has a binding to RabbitMQ's default exchange, which this leaves out. With an external RabbitMQ, run the same `rabbitmqctl` and `awk` on the broker, or look at both queues' bindings in its management UI: each needs bindings from `amq.topic`. A missing line or no grade: see "Analyses end, but repositories get no grade" in the troubleshooting reference.
5.  The next day, check that the nightly work ran. The daily CronJobs (`analysis-scheduler-service-sca-trigger`, `codacy-logs-prune`) must show a success since the install. The weekly ones (`resultsdb-cleanup` on Wednesdays, `srm-service-weekly-total-update-cron` on Mondays) show one after their first run. The suspended ones (dependency crawlers, container scanning, support bundle, advisory backfill, license enricher) are off on purpose:

    ```bash
    kubectl get cronjobs -n codacy \
      -o custom-columns='NAME:.metadata.name,SUSPENDED:.spec.suspend,LAST SUCCESS:.status.lastSuccessfulTime'
    ```

    Then the database jobs that `pg_cron` runs on each PostgreSQL server (the cluster reference lists them). Every row must say `succeeded`:

    ```sql
    -- in metricsaggregation on the main server, and in coveragedb on the coverage server
    SELECT jobid, status, count(*), max(start_time) FROM cron.job_run_details
    WHERE start_time > now() - interval '1 day' GROUP BY 1, 2 ORDER BY 1;
    ```

    With the bundled PostgreSQL: `kubectl exec -n codacy codacy-postgresql-0 -- psql -U codacy -d metricsaggregation -c "<the query>"`, and the same on `codacy-postgresql-coverage-0` with `-d coveragedb`. On an external server, the user or their database administrator runs it. A `failed` row with `connection failed` means `pg_cron` can't log in: see "pg_cron and pg_partman" in the cluster reference.

Hand over with a short summary for the user:

- **The files in `~/codacy`, and what each holds.** `values-secrets.yaml` and `values-codacy.yaml` must be backed up and kept private.
- **To upgrade:** `git -C chart pull && helm dependency update chart/codacy && ./upgrade.sh`.
- **When something breaks:** Admin › Support creates a support bundle with every pod's logs from the last 7 days.
- **What's left for production:** TLS, email (`global.email`), monitoring, and backups of PostgreSQL. Mention only the ones that apply.
- **The license's end:** the date when analysis stops, from `check-license.sh`. Codacy needs a new license before then.

## Troubleshooting

[references/troubleshooting.md](references/troubleshooting.md) lists the failures seen in real installs: images that can't be pulled, pods that crash while PostgreSQL starts, logins that come back to the login page, analyses that never start, and messages in the logs that are harmless.
