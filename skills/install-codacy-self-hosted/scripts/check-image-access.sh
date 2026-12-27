#!/usr/bin/env bash
# Checks that the Docker Hub account in a docker-registry Secret can pull every private image Codacy uses,
# before installing. Docker Hub grants pull access one repository at a time, so each repository is checked.
#
# Usage: check-image-access.sh <namespace> <chart dir> [helm template arguments, such as --values files]
#   check-image-access.sh codacy chart/codacy --values values-secrets.yaml --values values-codacy.yaml
#
# Reads the Secret named docker-credentials (the name Codacy's workers always pull with).
# Prints repository names only, never the credentials. Exit codes: 0 all pullable, 1 some not, 2 setup error.
set -uo pipefail

if [ $# -lt 2 ]; then
  sed -n '2,9p' "$0"; exit 2
fi
namespace=$1 chart=$2; shift 2
secret=docker-credentials

# The chart's images and the images the workers start (codacy/*-sh), plus the private analysis tools that the
# workers start during analyses. Public tool images (most of them) need no access.
rendered=$(helm template codacy "$chart" --namespace "$namespace" "$@" 2>&1) || {
  echo "helm template failed:"; printf '%s\n' "$rendered" | tail -5; exit 2; }
repos=$(printf '%s' "$rendered" | grep -oE 'codacy/[a-z0-9-]+-sh\b' | sort -u)
repos="$repos
codacy/related-code-graph
codacy/stack-discovery
codacy/repository-setup
codacy/ai-detect"
# The scan jobs that active-analysis-manager starts, when it's on: container scanning (Trivy) and DAST (ZAP)
if printf '%s' "$rendered" | grep -q 'codacy/active-analysis-manager-sh'; then
  repos="$repos
codacy/codacy-trivy-container-scan
codacy/codacy-zap"
fi

auth=$(kubectl get secret "$secret" -n "$namespace" -o jsonpath='{.data.\.dockerconfigjson}' 2>/dev/null \
  | base64 -d 2>/dev/null | grep -o '"auth": *"[^"]*"' | head -1 | sed 's/.*"\([^"]*\)"$/\1/')
if [ -z "$auth" ]; then
  echo "No Docker Hub credentials in Secret $secret in namespace $namespace."
  echo "Create it with: kubectl create secret docker-registry $secret --namespace $namespace --docker-username=... --docker-password=..."
  exit 2
fi

# A Docker Hub token's payload lists "actions":["pull"] for a repository only when the account can pull it
b64url_decode() { local s; s=$(tr '_-' '/+'); while [ $(( ${#s} % 4 )) -ne 0 ]; do s="$s="; done; printf '%s' "$s" | base64 -d 2>/dev/null; }

missing=0 total=0
for repo in $repos; do
  total=$((total + 1))
  resp=$(curl -s -w '\n%{http_code}' -H "Authorization: Basic $auth" \
    "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$repo:pull")
  code=${resp##*$'\n'}
  if [ "$code" = 401 ]; then echo "Docker Hub rejected the username or password in Secret $secret."; exit 1; fi
  if [ "$code" != 200 ]; then echo "Docker Hub answered HTTP $code for $repo: check the network and try again."; exit 2; fi
  token=$(printf '%s' "${resp%$'\n'*}" | grep -o '"token":"[^"]*"' | cut -d'"' -f4)
  if printf '%s' "$token" | cut -d. -f2 | b64url_decode | grep -q '"actions":\["pull"'; then
    echo "ok       $repo"
  else
    echo "NO PULL  $repo"; missing=$((missing + 1))
  fi
done

if [ "$missing" -eq 0 ]; then
  echo "The account can pull all $total private repositories."
else
  echo "$missing of $total repositories can't be pulled. Codacy must give the account access to them before installing."
  exit 1
fi
