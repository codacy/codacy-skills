# Installing on one machine with k3s

All of Codacy on one Linux machine, with [k3s](https://k3s.io/): for evaluation, tests, or a small team. Every step here was run on a fresh machine with the preview.

## Contents

1. The machine
2. Install k3s
3. Install the NGINX Ingress Controller
4. The address
5. `values-codacy.yaml` for one machine
6. Remaining steps

## 1. The machine

| | Minimum | Recommended |
|---|---|---|
| CPU | 8 threads, x86_64 | 16 threads |
| Memory | 16 GB | 32 GB or more |
| Disk | 100 GB free | 200 GB |
| OS | Ubuntu 24.04 (others work with their package names) | |
| Network | Nothing else on ports 80 and 443; outbound HTTPS to Docker Hub and the Git provider | |

- **x86_64 only.** The analysis tools' images are amd64, so an Arm machine (including Apple silicon in a VM) can't run analyses.
- **Analyses at once.** With the minimum, one analysis runs at a time, and its tools one or two at a time. Each tool reserves 1 vCPU and 3 GB.
- **The size file.** `values-size-small.yaml` sizes the services for a 12 to 16 GB machine. On a larger machine, use `values-production.yaml` as the base instead, and set `dedicatedMax` to what fits.

Check the machine, and install the NFS client. Each analysis worker serves the repository's files to the tools' pods over NFS:

```bash
uname -m      # x86_64
nproc         # 8 or more
free -g       # total 15 or more (a 16 GB machine shows 15)
df -h /       # 100G or more available
sudo ss -ltn '( sport = :80 or sport = :443 )'   # must list nothing
sudo apt update && sudo apt install -y nfs-common git curl openssl
```

On other distributions, the NFS client package is `nfs-utils` (Fedora, RHEL, Arch). If a firewall is on (`sudo ufw status`), allow ports 80 and 443 and the pod and service networks: `sudo ufw allow 80,443/tcp`, `sudo ufw allow from 10.42.0.0/16`, `sudo ufw allow from 10.43.0.0/16`.

On a laptop, keep it plugged in and turn off automatic suspend: Codacy stops while the machine sleeps.

## 2. Install k3s

Ask before running this: it installs a system service. k3s comes without its Traefik ingress controller, because Codacy's routes need NGINX (cluster reference, section 3). The version is the one the preview is tested on:

```bash
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=v1.37.2+k3s1 INSTALL_K3S_EXEC="server --disable traefik" sh -
mkdir -p ~/.kube
sudo cat /etc/rancher/k3s/k3s.yaml > ~/.kube/config
chmod 600 ~/.kube/config
echo 'export KUBECONFIG=~/.kube/config' >> ~/.bashrc
export KUBECONFIG=~/.kube/config
kubectl get nodes     # Ready after about a minute
```

- **`KUBECONFIG` matters.** k3s's own kubeconfig is readable only by root, so `kubectl` fails with a permission error unless `KUBECONFIG` points at the copy. Terminals opened before the `.bashrc` change need the `export` too.
- **What k3s brings.** It starts again with the machine, and includes local volumes (its default StorageClass, `local-path`), DNS, and a load balancer that binds ports 80 and 443 on the machine.

Install Helm 3 if it's missing. Its installer asks for `sudo` to write to `/usr/local/bin`; `HELM_INSTALL_DIR=~/.local/bin USE_SUDO=false` installs it in the home folder instead:

```bash
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
helm version    # v3.19 or later
```

## 3. Install the NGINX Ingress Controller

After the chart is downloaded (SKILL.md step 4), install the controller with the chart's values file, pinned to the version tested. Note for the user: the Kubernetes project retired this controller in March 2026, and a later version of the chart won't need it.

```bash
cd ~/codacy
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update
helm upgrade --install nginx-ingress ingress-nginx/ingress-nginx --version 4.15.1 \
  --namespace ingress-nginx --create-namespace --values chart/values-files/values-nginx.yaml
kubectl get service -n ingress-nginx    # type LoadBalancer, the machine's IP under EXTERNAL-IP, ports 80 and 443
```

## 4. The address

- **With DNS:** point a name at the machine's IP address, as in the cluster reference.
- **Without DNS, for evaluation:** use a `nip.io` name, which resolves to the IP address inside it. Other computers on the network can open Codacy with it.

  ```bash
  IP=$(ip -4 route get 1.1.1.1 | awk '{for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1)}')
  echo "http://codacy.$IP.nip.io"
  getent hosts "codacy.$IP.nip.io"    # must print the same IP
  ```

  If `getent` prints nothing, the router blocks DNS answers that point at private addresses: use a real name.

Over plain `http://`, users must type `http://` exactly. The NGINX Ingress Controller also answers `https://`, with a placeholder certificate, and Codacy refuses requests from an address it wasn't configured with.

**Webhooks need a public HTTPS address.** Without one, GitHub can't send events: new commits and pull requests aren't analyzed on their own, and users reanalyze from Codacy instead. For a test session, a Cloudflare quick tunnel gives one: `cloudflared tunnel --url http://localhost:80` prints a `https://….trycloudflare.com` address. Use it as Codacy's URL and in the Git provider's settings, and remember that it changes each time the tunnel starts.

## 5. `values-codacy.yaml` for one machine

For evaluation with the bundled PostgreSQL, generate the secrets with `new-values-secrets.sh --bundled-postgres`. It creates all the databases on its first start. Then `values-codacy.yaml` only needs the address and the license:

```yaml
global:
  codacy:
    url: http://codacy.192.168.1.50.nip.io
    backendUrl: http://codacy.192.168.1.50.nip.io
    license: "the license Codacy gave you"            # required: without a valid license, nothing is analyzed
    licensePublicKey: "the public key Codacy gave you"
codacy-ingress:
  ingress:
    hostname:
      app: codacy.192.168.1.50.nip.io
      api: codacy.192.168.1.50.nip.io
```

For a small team that keeps its data, use an external PostgreSQL as in the cluster reference (section 5), and its `values-codacy.yaml` template, without `--bundled-postgres`.

In `upgrade.sh`, use `chart/codacy/values-size-small.yaml` as the base on a 12 to 16 GB machine.

## 6. Remaining steps

Continue with SKILL.md step 5. When Codacy runs, a reboot restarts everything by itself. The Java services restart a few times until PostgreSQL is up again.

To remove Codacy and its data: `helm uninstall codacy -n codacy && kubectl delete namespace codacy`. To remove k3s too: `/usr/local/bin/k3s-uninstall.sh`. Ask before either: they delete data.
