#!/usr/bin/env bash
# Creates a self-signed certificate used only to sign local builds of Notch Space.
# macOS ties permissions such as Accessibility to the signature, so signing every build
# with the same certificate keeps them. Safe to run again: it does nothing if one exists.
#
# The key lives in its own keychain, outside the normal search list. The random password of
# that keychain is stored in the login keychain. Nothing is trusted system-wide.
set -euo pipefail

NAME="Notch Space Local Signing"
KEYCHAIN="$HOME/Library/Keychains/notchspace-signing.keychain-db"
SERVICE="com.duyhung.notchspace.signing"

if [[ -f "$KEYCHAIN" ]] && security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "Signing certificate already exists."
    exit 0
fi
if [[ -f "$KEYCHAIN" ]]; then
    echo "Error: $KEYCHAIN exists but has no certificate. Check it before running this again." >&2
    exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
chmod 700 "$WORK"

cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = $NAME
[v3]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

PASSWORD="$(/usr/bin/openssl rand -hex 24)"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$WORK/cert.cnf" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/cert.p12" -passout "pass:$PASSWORD"

security add-generic-password -U -a "$USER" -s "$SERVICE" -w "$PASSWORD"
security create-keychain -p "$PASSWORD" "$KEYCHAIN"
security import "$WORK/cert.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null
# Lets codesign use the key without a dialog on every build
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASSWORD" "$KEYCHAIN" >/dev/null
echo "Created signing certificate \"$NAME\"."
