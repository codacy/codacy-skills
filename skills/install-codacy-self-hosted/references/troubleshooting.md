# Troubleshooting a Codacy Self-hosted install

Failures seen in real installs of the preview, with their causes and fixes. Start with the pods, the namespace's events, and the logs of the pod that's failing:

```bash
kubectl get pods -n codacy                                     # anything not Running or Completed, or restarting
kubectl get events -n codacy --sort-by=.lastTimestamp | tail -20
kubectl logs -n codacy deploy/codacy-api --since=30m | grep -i error      # the website and API
kubectl get pods -n codacy --field-selector=status.phase=Pending -o name \
  | xargs -r kubectl describe -n codacy | grep -A6 '^Events:'            # why pods are Pending
```

## Install and start

**Pods in `ImagePullBackOff` or `ErrImagePull`, with `pull access denied` or `insufficient_scope`**
- **Cause:** the Docker Hub account can't pull one of the private repositories. Docker Hub gives the same error for a repository or tag that doesn't exist.
- **Fix:** run `scripts/check-image-access.sh` (SKILL.md step 6). It names every repository the account can't pull. Codacy gives access, and the Secret stays as it is.

**Pods in `ErrImagePull` with `pull QPS exceeded`**
- **Cause:** the kubelet's own limit of 5 image pulls a second, in bursts of 10. A first install on one machine pulls about 30 images at once. It isn't a credentials problem.
- **Fix:** none needed: the pods start on a later retry.

**Pods stuck after the cause is fixed**
- **Cause:** Kubernetes waits up to 5 minutes between retries.
- **Fix:** restart the stuck pods now. Ask first: this deletes pods, which their Deployments recreate.

  ```bash
  kubectl get pods -n codacy --no-headers | awk '$3 ~ /ImagePull|ErrImage|CrashLoop|Error/ {print $1}' \
    | xargs -r kubectl delete pod -n codacy
  ```

**Java services restart a few times right after an install, upgrade or reboot**
- **Cause:** they start before PostgreSQL and RabbitMQ are ready.
- **Fix:** none needed if they settle within a few minutes. If PostgreSQL itself doesn't start, the services keep failing with connection timeouts: fix PostgreSQL first.

**Helm stops with `failed post-install` or `failed pre-upgrade` and a hook job named in the message**
- **Cause:** usually something the job needs: an image it can't pull, or a database it can't reach.
- **Fix:** read the job's log, for example `kubectl logs -n codacy job/codacy-databases`. Fix the cause and run `./upgrade.sh` again.

**`codacy-databases` fails with `permission denied` or `must be owner`**
- **Cause:** the `codacy` user doesn't own a database, or can't create one.
- **Fix:** see the cluster reference, section 5.

**metrics-aggregation-service or coverage-service fails its migrations**
- **Cause:** `pg_cron` and `pg_partman` aren't set up as the cluster reference (section 5) says. The usual reasons:
  - `codacy` isn't allowed to create `pg_cron`: it needs to be a superuser, or `rds_superuser` on Amazon RDS;
  - an admin created `pg_cron` beforehand;
  - `pg_partman` is newer than 5.2.4.

**Database jobs fail: `cron.job_run_details` shows `connection failed`**
- **Cause:** `pg_cron` logs in over `localhost` as `codacy` for each job, and the server asks for a password there. Nothing else shows it: partitions stop being maintained, and the cleanups don't run. The bundled PostgreSQL never has this problem, because it trusts `localhost`.
- **Fix:** set `cron.use_background_workers = on` and `max_worker_processes = 20`, then restart PostgreSQL (cluster reference, section 5). Check again the next day (SKILL.md step 9).

**Pods Pending with `Insufficient cpu` or `Insufficient memory`**
- **Platform pods:** the nodes are too small for the sizing file. Use a smaller base file, or add nodes.
- **Analysis tool pods:** this is expected. They wait for room and run when an earlier tool finishes.

**The Ingress has no address, or the browser can't reach Codacy**
- **Cause:** the NGINX Ingress Controller is missing, or the hostname doesn't resolve to it.
- **Fix:** run `kubectl get ingress -n codacy` and `kubectl get service -n ingress-nginx`, and check DNS with `getent hosts <hostname>`.

## Logging in

**GitHub says "The redirect_uri is not associated with this application"**
- **Cause:** the GitHub App lacks the Callback URL that Codacy returns to.
- **Fix:** add every URL listed in the Git provider reference. The error page's own URL shows the `redirect_uri` that Codacy sent.

**The login goes to the provider and back, then lands on Codacy's login page again**
- **The scheme:** if the browser was on `https://` while `global.codacy.url` says `http://`, or the other way around, the session cookie doesn't come back. The API's log shows `Invalid CORS request` or `Failed login`. Open Codacy at exactly its configured URL.
- **The App's name:** if `global.github.app.name` isn't the App's URL name, the login fails the same way. `scripts/github-app-values.sh` reads the name from GitHub, so rerun it.
- **Over `http://`:** this works on charts from December 2026 onwards. Earlier preview charts marked the session cookie `Secure`, which browsers drop over plain `http://` (except on `localhost`). Pull the chart again.

**No login button for the provider**
- **Cause:** its values file isn't applied.
- **Fix:** run `./upgrade.sh`, and check that the provider's `codacy-listener-*` pod is Running.

## Analyses

**A repository was added, but nothing is analyzed, and no `worker-` pod appears**
- **The license:** worker-manager starts no analysis without a valid license, and says why in its log every 10 minutes: `kubectl logs -n codacy deploy/codacy-worker-manager --since=30m | grep 'Analysis is paused'`. Admin › License shows the same. Fix the license (`scripts/check-license.sh`), run `./upgrade.sh`, and the waiting analyses start: worker-manager restarts when the license changes.
- **Then:** check that `codacy-worker-manager` is Running. Look in its log for errors: `kubectl logs -n codacy deploy/codacy-worker-manager --since=30m`.
- **A known issue:** if worker-manager started while PostgreSQL wasn't up, it can stop starting workers while its pod still looks healthy. Restart it, asking first: `kubectl rollout restart -n codacy deploy/codacy-worker-manager`. A worker should appear within a minute.

**Analyses end, but repositories get no grade, and pull requests get no status from Codacy**
- **Cause:** the engine's or portal's RabbitMQ queue has no bindings, so they receive no events. Both bind their queues only when they start, and give up if RabbitMQ doesn't answer within 10 seconds. A broker that lost its data while they ran has the same effect. The bundled RabbitMQ re-creates their bindings each time it starts; an external one doesn't.
- **Check:** the command in step 9 of the skill must show both queues with a count above 0. It leaves out the binding every queue has to RabbitMQ's default exchange, which doesn't deliver any events. With an external RabbitMQ, run it on the broker.
- **Fix:** restart both, asking first: `kubectl rollout restart -n codacy deploy/codacy-engine deploy/codacy-portal`. They bind again when they start. Repositories get their grade at their next analysis; reanalyze one to check.

**New commits and pull requests aren't analyzed on their own**
- **Cause:** the provider can't deliver webhooks to Codacy (Git provider reference, last section).
- **Fix:** reanalyze from Codacy in the meantime.

**An analysis tool fails, or an analysis ends as a partial failure**
- **The logs:** tool and worker pods are deleted when the analysis ends, but their logs are kept for 7 days. Admin › Support builds a support bundle with them. Without the browser: `kubectl -n codacy create job --from=cronjob/codacy-support-bundle bundle-1`.
- **On a small machine:** a tool can run out of memory on large files.
- **A file the tool can't parse** also ends an analysis as a partial failure, as on Codacy Cloud. The tool's log names the file, for example Opengrep's `Other syntax error at line <file>:<line>`.

**Where AI detection runs**
- Its pods are named `ai-detect-<hex>`, not `codacy-<tool>-<hex>` like the analysis tools, and the worker's log calls the task `AiInventory`.

**A pull request analysis fails with `UnknownHostException` in remote-provider-service's log**
- **Cause:** the cluster's DNS couldn't resolve the provider at that moment, which is common behind an unreliable home or office router.
- **Fix:** reanalyze the pull request. If it repeats, point the cluster's DNS at a reliable resolver.

## Messages that look alarming but are harmless

- `kamon.Init: Failed to disable the Kanela instrumentation agent` logged at ERROR by several services: metrics instrumentation is off on purpose.
- `Flyway upgrade recommended: PostgreSQL 17.x is newer than this version of Flyway`.
- `HikariConfig: using dataSourceClassName and ignoring jdbcUrl`.
- `there is already a transaction in progress` on a listener's first start, while it creates its database.
- `database "..." does not exist` in the bundled PostgreSQL's log during the first start, from services that connect before the databases are created.

## Getting help

Collect a support bundle (Admin › Support, or the job above) and send it to Codacy's support with the chart version (`git -C ~/codacy/chart log -1 --format=%h`) and what happened. The bundle masks secrets.
