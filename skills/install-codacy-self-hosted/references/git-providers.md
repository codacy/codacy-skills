# Connecting the Git provider

Users log in to Codacy with their Git provider, and Codacy reads repositories through it. Set up at least one. Each provider's values go in their own file in `~/codacy`, which `upgrade.sh` adds when it exists.

The full guides, with screenshots, are in the preview's docs: [GitHub App](https://github.com/codacy/docs/blob/sh/vnext-install-guide/docs/chart/configuration/integrations/github-app-create.md), [GitLab Cloud](https://github.com/codacy/docs/blob/sh/vnext-install-guide/docs/chart/configuration/integrations/gitlab-cloud.md), [GitLab Enterprise](https://github.com/codacy/docs/blob/sh/vnext-install-guide/docs/chart/configuration/integrations/gitlab-enterprise.md), [Bitbucket Cloud](https://github.com/codacy/docs/blob/sh/vnext-install-guide/docs/chart/configuration/integrations/bitbucket-cloud.md), [Bitbucket Server](https://github.com/codacy/docs/blob/sh/vnext-install-guide/docs/chart/configuration/integrations/bitbucket-server.md).

## GitHub and GitHub Enterprise: a GitHub App

### 1. Create the App

The user creates it in their browser: under the organization (`https://github.com/organizations/<org>/settings/apps/new`), or on GitHub Enterprise at `https://<github host>/organizations/<org>/settings/apps/new`. `$URL` below is Codacy's address, exactly as in `global.codacy.url`.

| Field | Value |
|---|---|
| GitHub App name | Any free name, such as `Codacy` or `codacy-<org>` |
| Homepage URL | `$URL` |
| Callback URL | Every URL below, using **Add Callback URL**. GitHub stops the login with "The redirect_uri is not associated with this application" if the one Codacy returns to is missing. GitHub: `$URL`, `$URL/login/GithubReadOnly`, `$URL/login/Github`. GitHub Enterprise: `$URL`, `$URL/login/GitHubEnterprise`. |
| Request user authorization (OAuth) during installation | On |
| Webhook: Active | On when GitHub can reach `$URL` over HTTPS, with the URL `$URL/api/v3/events/gh/app` (GitHub Enterprise: `$URL/api/v3/events/ghe/app`) and the webhook secret from step 2. Off otherwise: the install works, but new commits and pull requests aren't analyzed on their own. |
| Repository permissions | Checks, Issues, Pull requests, Webhooks, Commit statuses: Read and write. Contents, Custom properties, Merge queues, Metadata: Read-only. |
| Organization permissions | Custom properties, Members: Read-only. Webhooks: Read and write. |
| Account permissions | Email addresses: Read-only |
| Subscribe to events | Custom property, Custom property values, Merge group, Organization, Repository |
| Where can this GitHub App be installed? | Only on this account, unless repositories from other accounts will be added |

- **The Contents permission is needed.** Codacy clones repositories with the App, so without it private repositories can't be analyzed.
- **Events need the webhook URL and secret above.** Codacy refuses App events that aren't signed with the webhook secret in its values. `/2.0/events/gh/organization`, the URL earlier versions used, doesn't receive App events.
- **Merge queues.** With the Merge queues permission and the Merge group event, Codacy reports its status on the commits a GitHub merge queue tests, so a queue that requires Codacy's status can merge.
- **Two things to collect.** After creating the App, the user generates a client secret, and a private key (a `.pem` file) at the bottom of the App's page. They also note the **App ID**.
- **GitHub Enterprise is less tested.** Its callback path and webhook URL come from the preview's tests on a local install, not from a real GitHub Enterprise server yet. If the login fails with the redirect_uri message, the error page's URL shows the `redirect_uri` that Codacy sent: add exactly that as a Callback URL.

### 2. Write the values file

On the machine that runs Helm, with the `.pem` file there:

```bash
cd ~/codacy
APP_ID=123456                                         # the App ID from the App's page
KEY=$(ls -t ~/Downloads/*.private-key.pem | head -1)  # the private key GitHub downloaded
bash <skill-dir>/scripts/github-app-values.sh "$APP_ID" "$KEY"
# GitHub Enterprise:
# bash <skill-dir>/scripts/github-app-values.sh --enterprise github.example.com "$APP_ID" "$KEY"
```

The script:

- asks GitHub for the App's URL name and Client ID, using a token it signs with the private key;
- prompts for the client secret without echoing it. When the file already exists, Enter keeps the client secret in it, for a reinstall or a move to another machine;
- writes `values-github.yaml` (or `values-github-enterprise.yaml`) with mode 600;
- generates a webhook secret, or keeps the one already in the file. When it generates one, the user pastes it into the App's **Webhook secret** field. The value is in the file under `webhookSecret`. Let the user read it from the file; don't print it.

For GitHub Enterprise, add these to the file if they differ from the defaults: `isPrivateMode` (`"true"` when the server requires login to see anything) and `disableSSL` (`"true"` only for a server with a self-signed certificate, and only for tests).

Then apply it, and check the listener:

```bash
./upgrade.sh
kubectl get pods -n codacy | grep -e codacy-listener -e codacy-api
```

The upgrade restarts the services that read these settings and starts the provider's listener (`codacy-listener-gh`, or `codacy-listener-ghe`). Afterwards the user can delete the `.pem` file, whose contents are now in the values file, or keep it somewhere private.

## GitLab, GitLab Enterprise, Bitbucket Cloud and Bitbucket Server

These use an OAuth application (GitLab) or an OAuth consumer or application link (Bitbucket) instead of an App. Follow the provider's guide linked at the top for the fields. The callback paths there must match Codacy's address exactly, including `http` or `https`.

Write the values in their own file, for example `values-gitlab.yaml`, with the keys from `chart/codacy/values-production.yaml` (`global.gitlab`, `global.gitlabEnterprise`, `global.bitbucket`, `global.bitbucketEnterprise`). `chmod 600` the file, because it holds the provider's secret. Then run `./upgrade.sh`, and check the provider's listener pod.

To write the file, give the user a block that prompts for the secret with `read -rsp` and writes it, rather than asking for the secret in the chat.

## When the provider can't reach Codacy

Logins and analyses started from Codacy only need the browser and Codacy to reach the provider. Webhooks need the opposite: the provider must reach `$URL` over HTTPS with a certificate it trusts.

For a Codacy inside a private network with GitHub Cloud, the options are:

- a reverse proxy or load balancer that exposes only `/2.0/events/` to the internet;
- GitHub's published webhook IP ranges, allowed through the firewall;
- for a test session, a tunnel (k3s reference, section 4).
