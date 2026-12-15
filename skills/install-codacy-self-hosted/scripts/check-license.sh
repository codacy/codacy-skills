#!/usr/bin/env bash
# Checks the Codacy license in the Helm values before installing or upgrading: that it's set, that it's signed by
# the key in global.codacy.licensePublicKey, and until when Codacy analyzes with it. Without a valid license users
# can log in, but no analysis runs.
#
# Usage: check-license.sh <chart dir> [helm template arguments, such as --values files]
#   check-license.sh chart/codacy --values chart/codacy/values-production.yaml --values values-secrets.yaml --values values-codacy.yaml
#
# Reads the license from the chart's render, exactly as the install would use it. Prints the license's customer,
# seats, dates and features, never the license itself. Exit codes: 0 valid (or in its grace days), 1 not valid, 2
# setup error.
set -uo pipefail

if [ $# -lt 1 ]; then
  sed -n '2,10p' "$0"; exit 2
fi
chart=$1; shift

settings=$(helm template codacy "$chart" --show-only templates/components/settings.yaml "$@" 2>&1) || {
  echo "helm template failed:"; printf '%s\n' "$settings" | tail -5; exit 2; }
# The first match is the website's settings; the chart gives the same value to every service that reads it
# Helm quotes values Go-style, so a license given as JSON arrives with \" and \n escapes
setting() { printf '%s\n' "$settings" | grep -m1 "^  $1: " | sed -e "s/^  $1: *//" -e 's/^"//' -e 's/"$//' -e 's/\\"/"/g' -e 's/\\n//g'; }
license=$(setting CONFIG_FORCE_codacy_license_value)
public_key=$(setting CONFIG_FORCE_codacy_license_publicKey)

fail() { echo "NOT VALID: $1"; echo "Without a valid license users can log in, but Codacy analyzes nothing."; exit 1; }

if [ -z "$license" ]; then
  fail "no license is set. Put the license Codacy gave you in global.codacy.license."
fi
case "$license" in *'<---'*) fail "global.codacy.license still holds the template's placeholder." ;; esac
if [ -z "$public_key" ]; then
  fail "global.codacy.licensePublicKey is empty. Codacy gives the public key with the license."
fi

# The license file is {"license": base64(payload), "signature": base64(Ed25519 signature)}, or the base64 of it
file=$license
case "$file" in
  '{'*) ;;
  *) file=$(printf '%s' "$license" | base64 -d 2>/dev/null | LC_ALL=C tr -d '\n') ;;
esac
field() { printf '%s' "$1" | grep -o "\"$2\": *\"[^\"]*\"" | head -1 | sed 's/.*"\([^"]*\)"$/\1/'; }
payload_b64=$(field "$file" license)
signature_b64=$(field "$file" signature)
if [ -z "$payload_b64" ] || [ -z "$signature_b64" ]; then
  fail "this isn't a Codacy Self-hosted license file. Licenses of Codacy Self-hosted 17 and earlier don't work with this version: ask Codacy for a new one."
fi

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT
printf '%s' "$payload_b64" | base64 -d > "$work/payload" 2>/dev/null || fail "the license payload isn't base64."
printf '%s' "$signature_b64" | base64 -d > "$work/signature" 2>/dev/null || fail "the license signature isn't base64."
{ echo "-----BEGIN PUBLIC KEY-----"; printf '%s\n' "$public_key" | fold -w 64; echo "-----END PUBLIC KEY-----"; } > "$work/key.pem"

# Ed25519 needs OpenSSL 3 or later (macOS's LibreSSL can't verify it)
ssl=""
for candidate in openssl /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" version 2>/dev/null | grep -qE '^OpenSSL [3-9]'; then
    ssl=$candidate; break
  fi
done
if [ -z "$ssl" ]; then
  signature="not checked (needs OpenSSL 3 or later)"
elif "$ssl" pkeyutl -verify -pubin -inkey "$work/key.pem" -rawin -in "$work/payload" -sigfile "$work/signature" >/dev/null 2>&1; then
  signature="matches global.codacy.licensePublicKey"
else
  fail "the license's signature doesn't match global.codacy.licensePublicKey: the license was changed, or the key belongs to another license."
fi

payload=$(LC_ALL=C tr -d '\n' < "$work/payload")
number() { printf '%s' "$payload" | grep -o "\"$1\": *[0-9]*" | head -1 | grep -o '[0-9]*$'; }
version=$(number version)
[ "$version" = 1 ] || fail "license version ${version:-missing} isn't supported by this check."
customer=$(field "$payload" customer)
expires=$(field "$payload" expiresAt)
grace=$(number graceDays); grace=${grace:-0}
seats=$(number seats)
features=$(printf '%s' "$payload" | grep -o '"features": *{[^}]*}' | grep -o '"[^"]*": *true' | cut -d'"' -f2 | paste -sd, - | sed 's/,/, /g')

# GNU date, then BSD date (macOS)
epoch() { date -u -d "$1" +%s 2>/dev/null || date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "${1%%.*}" +%s 2>/dev/null || date -u -j -f '%Y-%m-%dT%H:%M:%S' "${1%%.*}" +%s 2>/dev/null; }
expires_at=$(epoch "$expires") || true
[ -n "$expires_at" ] || fail "the license's expiry date ($expires) can't be read."
stops_at=$((expires_at + grace * 86400))
now=$(date -u +%s)
day() { date -u -d "@$1" +%Y-%m-%d 2>/dev/null || date -u -r "$1" +%Y-%m-%d; }

echo "Customer:        $customer"
echo "Seats:           ${seats:-?}"
echo "Expires:         $(day "$expires_at")"
echo "Analysis stops:  $(day "$stops_at") (after $grace grace days)"
echo "Features:        ${features:-none}"
echo "Signature:       $signature"

if [ "$now" -lt "$expires_at" ]; then
  echo "VALID: Codacy analyzes until $(day "$stops_at"). Renew before then."
elif [ "$now" -le "$stops_at" ]; then
  echo "EXPIRED, IN GRACE DAYS: Codacy analyzes until $(day "$stops_at"). Ask Codacy for a new license now."
else
  fail "the license expired on $(day "$expires_at") and its grace days ended on $(day "$stops_at")."
fi
