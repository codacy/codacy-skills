#!/usr/bin/env bash
# Checks a cluster and this machine against Codacy Self-hosted's requirements before installing. Read-only, except
# --check-nodes, which starts one short-lived pod per node in the namespace and deletes it afterwards.
#
# Usage: preflight.sh [--namespace codacy] [--check-nodes]
#   --check-nodes  check on every node that privileged pods start and that an NFS client (mount.nfs) is installed
#
# Prints one line per check: OK, WARN (works, but read the note) or FAIL (fix before installing).
set -uo pipefail

namespace=codacy check_nodes=false
while [ $# -gt 0 ]; do
  case $1 in
    --namespace) namespace=$2; shift 2 ;;
    --check-nodes) check_nodes=true; shift ;;
    *) sed -n '2,8p' "$0"; exit 2 ;;
  esac
done

fails=0 warns=0
ok()   { echo "OK    $*"; }
warn() { echo "WARN  $*"; warns=$((warns + 1)); }
fail() { echo "FAIL  $*"; fails=$((fails + 1)); }

# Tools on this machine
for tool in kubectl helm git openssl curl; do
  command -v "$tool" >/dev/null && ok "$tool installed" || fail "$tool isn't installed"
done
if command -v helm >/dev/null; then
  hv=$(helm version --template '{{.Version}}' 2>/dev/null)
  case $hv in
    v3.*) minor=${hv#v3.}; minor=${minor%%.*}
          [ "$minor" -ge 19 ] && ok "Helm $hv" || fail "Helm $hv: version 3.19 or later is needed" ;;
    v4.*) warn "Helm $hv: the chart is tested with Helm 3 (3.19 or later)" ;;
    *)    fail "Helm version not recognized: $hv" ;;
  esac
fi

# The cluster
if ! kubectl version >/dev/null 2>&1; then
  fail "kubectl can't reach a cluster (context: $(kubectl config current-context 2>/dev/null || echo none))"
  echo "$fails failed, $warns warnings"; exit 1
fi
ok "Cluster reachable, context $(kubectl config current-context), Kubernetes $(kubectl version 2>/dev/null | sed -n 's/^Server Version: //p')"

# Nodes: architecture, readiness and size
nodes=$(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.metadata.labels.kubernetes\.io/arch}{" "}{.status.allocatable.cpu}{" "}{.status.allocatable.memory}{" "}{range .status.conditions[?(@.type=="Ready")]}{.status}{end}{"\n"}{end}')
cpu_m=0 mem_mi=0 count=0 amd64=0
while read -r name arch cpu mem ready; do
  [ -n "$name" ] || continue
  count=$((count + 1))
  [ "$arch" = amd64 ] && amd64=$((amd64 + 1)) || warn "Node $name is $arch: Codacy's analysis images are amd64 only, so analyses never run there"
  [ "$ready" = True ] || warn "Node $name isn't Ready"
  case $cpu in *m) c=${cpu%m} ;; *) c=$((cpu * 1000)) ;; esac
  case $mem in
    *Ki) m=$(( ${mem%Ki} / 1024 )) ;; *Mi) m=${mem%Mi} ;; *Gi) m=$(( ${mem%Gi} * 1024 )) ;; *) m=$(( mem / 1048576 )) ;;
  esac
  cpu_m=$((cpu_m + c)) mem_mi=$((mem_mi + m))
done <<< "$nodes"
[ "$amd64" -gt 0 ] && ok "$amd64 of $count nodes are amd64" || fail "No amd64 node: analyses can't run"
cpus=$((cpu_m / 1000)) gib=$((mem_mi / 1024))
if [ "$cpus" -ge 14 ] && [ "$gib" -ge 34 ]; then ok "Allocatable: $cpus vCPUs, $gib GiB (Kubernetes small installation: 14 vCPUs, 36 GB)"
elif [ "$cpus" -ge 7 ] && [ "$gib" -ge 14 ]; then warn "Allocatable: $cpus vCPUs, $gib GiB: enough for the single-node minimum (values-size-small.yaml, one analysis at a time), not for a production cluster"
else fail "Allocatable: $cpus vCPUs, $gib GiB: below the minimum of 8 vCPUs and 16 GB"; fi

# Storage: the bundled RabbitMQ and RustFS (and the bundled PostgreSQL, if used) need volumes
default_sc=$(kubectl get storageclass -o jsonpath='{range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name}{" "}{end}')
[ -n "$default_sc" ] && ok "Default StorageClass: $default_sc" || fail "No default StorageClass: the bundled RabbitMQ and RustFS can't get volumes"

# Ingress: today's chart routes with regex paths that only the NGINX Ingress Controller serves
classes=$(kubectl get ingressclass -o jsonpath='{range .items[*]}{.metadata.name}{"="}{.spec.controller}{" "}{end}' 2>/dev/null)
case $classes in
  *k8s.io/ingress-nginx*|*nginx*) ok "Ingress classes: $classes" ;;
  "") fail "No IngressClass: install the NGINX Ingress Controller (see references/cluster.md)" ;;
  *) fail "Ingress classes: $classes. Codacy's routes need the NGINX Ingress Controller, alongside any other controller (see references/cluster.md)" ;;
esac

# Namespace and Pod Security: analysis workers run privileged pods
if kubectl get namespace "$namespace" >/dev/null 2>&1; then
  level=$(kubectl get namespace "$namespace" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}')
  case $level in
    ""|privileged) ok "Namespace $namespace exists, Pod Security enforce: ${level:-not set}" ;;
    *) fail "Namespace $namespace enforces Pod Security '$level': Codacy's workers need privileged pods. Run: kubectl label namespace $namespace pod-security.kubernetes.io/enforce=privileged --overwrite" ;;
  esac
  kubectl get secret docker-credentials -n "$namespace" >/dev/null 2>&1 \
    && ok "Secret docker-credentials exists in $namespace" \
    || warn "No Secret docker-credentials in $namespace yet (the install step creates it)"
else
  warn "Namespace $namespace doesn't exist yet (the install step creates it)"
fi

# Optional: privileged pods and an NFS client on each node
if [ "$check_nodes" = true ]; then
  if ! kubectl get namespace "$namespace" >/dev/null 2>&1; then
    fail "--check-nodes needs the namespace $namespace: create it first"
  else
    for name in $(kubectl get nodes -l kubernetes.io/arch=amd64 -o jsonpath='{.items[*].metadata.name}'); do
      pod="codacy-preflight-$(printf '%s' "$name" | tr -c 'a-z0-9-' '-' | cut -c1-40)-$$"
      if ! kubectl run "$pod" -n "$namespace" --image=busybox:1.37.0 --restart=Never --quiet \
        --overrides="{\"spec\":{\"nodeName\":\"$name\",\"containers\":[{\"name\":\"check\",\"image\":\"busybox:1.37.0\",\"securityContext\":{\"privileged\":true},\"command\":[\"chroot\",\"/host\",\"/bin/sh\",\"-c\",\"for p in /sbin/mount.nfs /usr/sbin/mount.nfs /usr/bin/mount.nfs; do [ -x \$p ] && echo nfs-client-found && exit 0; done; echo nfs-client-missing\"],\"volumeMounts\":[{\"name\":\"host\",\"mountPath\":\"/host\"}]}],\"volumes\":[{\"name\":\"host\",\"hostPath\":{\"path\":\"/\"}}],\"tolerations\":[{\"operator\":\"Exists\"}]}}" \
        >/dev/null 2>&1; then
        fail "Node $name: a privileged pod was refused. Codacy's workers need privileged pods (Pod Security, policy engine or the platform)"
        continue
      fi
      kubectl wait -n "$namespace" --for=jsonpath='{.status.phase}'=Succeeded "pod/$pod" --timeout=90s >/dev/null 2>&1
      result=$(kubectl logs -n "$namespace" "$pod" 2>/dev/null | tail -1)
      case $result in
        nfs-client-found) ok "Node $name: privileged pods start, NFS client installed" ;;
        nfs-client-missing) fail "Node $name: no NFS client (mount.nfs). Install nfs-common (Debian, Ubuntu) or nfs-utils (RHEL, Amazon Linux, Fedora)" ;;
        *) warn "Node $name: couldn't check the NFS client (the node's OS may have no shell, as on Bottlerocket or Container-Optimized OS); confirm that it can mount NFS" ;;
      esac
      kubectl delete pod -n "$namespace" "$pod" --wait=false >/dev/null 2>&1
    done
  fi
fi

echo "$fails failed, $warns warnings"
[ "$fails" -eq 0 ]
