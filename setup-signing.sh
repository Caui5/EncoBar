#!/bin/bash
# One-time local signing identity for this Mac. No changes to certificate trust.
set -euo pipefail
cd "$(dirname "$0")"
name="EncoBar Local Code Signing"
keychain="$HOME/Library/Keychains/login.keychain-db"
fingerprint() {
  /usr/bin/security find-certificate -c "$name" -Z "$keychain" 2>/dev/null | awk '/^SHA-1 hash:/ {print $3}' || true
}
if [[ -n "$(fingerprint)" ]]; then
    echo "Certificate already exists. Reusing the existing identity."
    exit 0
fi
umask 077
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/config" <<'CONF'
[req]
prompt=no
distinguished_name=dn
x509_extensions=sign
[dn]
CN=EncoBar Local Code Signing
[sign]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
subjectKeyIdentifier=hash
CONF
export ENCO_KEY_PASSWORD="$(/usr/bin/openssl rand -hex 32)"
/usr/bin/openssl req -new -x509 -newkey rsa:3072 -sha256 -days 3650 -config "$tmp/config" -passout env:ENCO_KEY_PASSWORD -keyout "$tmp/key" -out "$tmp/cert"
/usr/bin/openssl pkcs12 -export -inkey "$tmp/key" -in "$tmp/cert" -passin env:ENCO_KEY_PASSWORD -passout env:ENCO_KEY_PASSWORD -name "$name" -out "$tmp/identity.p12"
/usr/bin/security import "$tmp/identity.p12" -k "$keychain" -f pkcs12 -P "$ENCO_KEY_PASSWORD" -T /usr/bin/codesign -x
unset ENCO_KEY_PASSWORD
test -n "$(fingerprint)"
