# Installing on one machine with MicroK8s

All of Codacy on one Ubuntu machine with [MicroK8s](https://microk8s.io/). Earlier Codacy Self-hosted versions documented this setup. The preview hasn't been run on MicroK8s yet, so tell the user, and prefer k3s (k3s reference) unless they want MicroK8s.

The machine needs the same as for k3s (k3s reference, section 1), plus about 1 more vCPU and 1 GB of memory for MicroK8s itself.

## 1. Install MicroK8s

Ask before running these: they install MicroK8s and change its configuration.

```bash
sudo apt update && sudo apt install -y nfs-common git curl openssl
sudo snap install microk8s --classic --channel=1.33/stable
sudo usermod -a -G microk8s $USER
newgrp microk8s
microk8s status --wait-ready
microk8s disable ha-cluster --force    # one node: better performance
```

Allow privileged pods (analysis workers run them), then enable DNS, local volumes and the ingress controller:

```bash
sudo mkdir -p /var/snap/microk8s/current/args
echo "--allow-privileged=true" | sudo tee -a /var/snap/microk8s/current/args/kube-apiserver
microk8s stop && microk8s start && microk8s status --wait-ready
microk8s enable dns
microk8s enable hostpath-storage
microk8s enable ingress
microk8s status --wait-ready    # dns, hostpath-storage and ingress under "enabled"
```

If an addon fails to enable, run its `microk8s enable` again. MicroK8s's ingress addon is the NGINX Ingress Controller, so there's nothing else to install for ingress.

Give Helm and kubectl a kubeconfig:

```bash
mkdir -p ~/.kube
microk8s config > ~/.kube/config
chmod 600 ~/.kube/config
```

With that file, a separately installed `kubectl` works. Without one, use `microk8s kubectl`, or `alias kubectl='microk8s kubectl'`. The scripts in this skill call `kubectl`, so one of the two is needed.

## 2. Install Codacy

Continue with SKILL.md step 3. The differences from k3s:

- **The MicroK8s values file.** In `upgrade.sh`, add `--values chart/codacy/values-microk8s.yaml` right after the base sizing file. It sizes the services for MicroK8s, and points the installer of the analysis tools' security profile at MicroK8s's kubelet folder (`/var/snap/microk8s/common/var/lib/kubelet`). Without it, analyses fail to start their tools.
- **The render and image checks.** Use the same files there.
- **The address.** As in the k3s reference, section 4, with the machine's IP address.
