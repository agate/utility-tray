#!/bin/sh
# For the repository owner, once: make the certificate that release builds are signed with, and store it as
# two GitHub Actions secrets (RELEASE_CERT_P12, RELEASE_CERT_PASSWORD). Nothing is kept on this Mac.
# Why: macOS ties privacy permissions to the signer. With one fixed certificate, a user who updates to a new
# release keeps the permissions they gave; without it every release is a new program to macOS.
# If the secrets are ever lost, run this again: users then allow each permission one more time.
#   sh scripts/make-release-cert.sh [owner/repo]
set -eu
REPO="${1:-agate/utility-tray}"
NAME="Utility Tray Release Signing"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
chmod 700 "$TMP"
PASS=$(/usr/bin/openssl rand -hex 16)

openssl req -x509 -newkey rsa:2048 -days 7300 -nodes -subj "/CN=$NAME" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:false" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
# -legacy: the macOS keychain cannot read OpenSSL 3's default PKCS#12 encryption.
LEGACY=""
if openssl pkcs12 -help 2>&1 | grep -q -- "-legacy"; then LEGACY="-legacy"; fi
# shellcheck disable=SC2086
openssl pkcs12 -export $LEGACY -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
    -out "$TMP/id.p12" -passout "pass:$PASS"

base64 -i "$TMP/id.p12" | gh secret set RELEASE_CERT_P12 -R "$REPO"
printf '%s' "$PASS" | gh secret set RELEASE_CERT_PASSWORD -R "$REPO"
echo "Stored both secrets in $REPO. Certificate:"
openssl x509 -in "$TMP/cert.pem" -noout -fingerprint -sha1 -enddate
