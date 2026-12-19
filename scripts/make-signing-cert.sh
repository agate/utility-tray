#!/bin/sh
# One time: make a self-signed code-signing identity, "Utility Tray Local Signing", in your login keychain.
# macOS ties privacy permissions to the signer, so builds signed with it keep the permissions you gave.
# macOS asks for your login password once, to trust the certificate for code signing.
set -eu
NAME="Utility Tray Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if /usr/bin/security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$NAME\""; then
    echo "\"$NAME\" already exists: nothing to do."
    exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PASS=$(/usr/bin/openssl rand -hex 16)

openssl req -x509 -newkey rsa:2048 -days 3650 -nodes -subj "/CN=$NAME" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:false" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
# -legacy: the macOS keychain cannot read OpenSSL 3's default PKCS#12 encryption.
LEGACY=""
if openssl pkcs12 -help 2>&1 | grep -q -- "-legacy"; then LEGACY="-legacy"; fi
# shellcheck disable=SC2086
openssl pkcs12 -export $LEGACY -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
    -out "$TMP/id.p12" -passout "pass:$PASS"

/usr/bin/security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
echo "macOS will now ask for your login password, to trust the certificate for code signing."
/usr/bin/security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

if /usr/bin/security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "Made \"$NAME\". Now run: sh scripts/bundle.sh && sh scripts/install.sh"
    echo "The first build asks whether codesign may use the key: type your password and click Always Allow."
else
    echo "error: the identity was imported but is not valid for code signing" >&2
    exit 1
fi
