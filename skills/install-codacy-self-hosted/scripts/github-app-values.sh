#!/usr/bin/env bash
# Writes the Helm values for a GitHub App: values-github.yaml (GitHub Cloud) or values-github-enterprise.yaml.
# Asks GitHub for the App's URL name (slug) and Client ID with a token signed by the App's private key, so those two
# can't be mistyped, and that also proves the App ID and the key belong together.
#
# Usage: github-app-values.sh [--enterprise <hostname>] <App ID> <private key .pem file> [output file]
#
# Reads the client secret from the terminal without echoing it; with an existing output file, Enter keeps its client
# secret, for a reinstall or a move to another machine. Keeps the webhook secret of an existing output file, so the
# App's settings stay valid; otherwise generates one and prints where to find it.
set -euo pipefail

host=""
if [ "${1:-}" = --enterprise ]; then host=${2:?hostname of GitHub Enterprise}; shift 2; fi
if [ $# -lt 2 ]; then sed -n '2,10p' "$0"; exit 2; fi
app_id=$1 pem=$2
if [ -n "$host" ]; then api="https://$host/api/v3" key=githubEnterprise default_out=values-github-enterprise.yaml
else api="https://api.github.com" key=github default_out=values-github.yaml; fi
out=${3:-$default_out}
[ -r "$pem" ] || { echo "Can't read the private key file $pem"; exit 2; }

b64url() { base64 | tr -d '=\n' | tr '/+' '_-'; }
now=$(date +%s)
jwt="$(printf '{"alg":"RS256","typ":"JWT"}' | b64url).$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$app_id" | b64url)"
jwt="$jwt.$(printf '%s' "$jwt" | openssl dgst -sha256 -sign "$pem" | b64url)"
app=$(curl -s -H "Authorization: Bearer $jwt" -H "Accept: application/vnd.github+json" "$api/app")
unset jwt
slug=$(printf '%s' "$app" | grep -o '"slug": *"[^"]*"' | head -1 | cut -d'"' -f4 || true)
client_id=$(printf '%s' "$app" | grep -o '"client_id": *"[^"]*"' | head -1 | cut -d'"' -f4 || true)
if [ -z "$slug" ] || [ -z "$client_id" ]; then
  echo "GitHub didn't recognize App ID $app_id with that key. Its answer:"
  printf '%s\n' "$app" | head -5
  exit 1
fi
echo "GitHub App: $slug (Client ID $client_id)"

webhook_secret="" current_client_secret=""
if [ -e "$out" ]; then
  webhook_secret=$(grep -o 'webhookSecret: *"[^"]*"' "$out" | head -1 | cut -d'"' -f2 || true)
  current_client_secret=$(grep -o 'clientSecret: *"[^"]*"' "$out" | head -1 | cut -d'"' -f2 || true)
fi
new_webhook_secret=false
if [ -z "$webhook_secret" ]; then webhook_secret=$(openssl rand -hex 32); new_webhook_secret=true; fi

if [ -n "$current_client_secret" ]; then
  read -rsp "Client secret (Enter keeps the one in $out): " client_secret; echo
  client_secret=${client_secret:-$current_client_secret}
else
  read -rsp "Client secret (Generate a new client secret on the App's page): " client_secret; echo
fi
unset current_client_secret
[ -n "$client_secret" ] || { echo "No client secret given"; exit 1; }
private_key=$(grep -v -- '-----' "$pem" | tr -d '\n')

umask 077
{
  echo "global:"
  echo "  $key:"
  echo '    enabled: "true"'
  echo '    login: "true"'
  if [ -n "$host" ]; then
    echo "    hostname: \"$host\""
    echo '    protocol: "https"'
    echo '    port: 443'
  fi
  echo "    clientId: \"$client_id\""
  echo "    clientSecret: \"$client_secret\""
  echo "    webhookSecret: \"$webhook_secret\""
  echo "    app:"
  echo "      name: \"$slug\""
  echo "      id: \"$app_id\""
  echo "      privateKey: \"$private_key\""
} > "$out"
chmod 600 "$out"
unset client_secret private_key
echo "Wrote $out (mode 600)."
if [ "$new_webhook_secret" = true ]; then
  echo "A new webhook secret is in $out (webhookSecret): paste it into the App's Webhook secret field."
fi
