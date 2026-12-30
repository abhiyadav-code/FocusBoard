#!/bin/bash
#
# Creates the self-signed code signing identity FocusBoard builds with.
#
# Why this exists, and why it is not optional housekeeping:
#
# An ad-hoc signature (`CODE_SIGN_IDENTITY = "-"`) has no identity to anchor to,
# so the bundle's designated requirement is a bare hash of its own contents:
#
#     designated => cdhash H"…"
#
# TCC stores a permission grant against that requirement. Every rebuild changes
# the hash, so macOS sees a different application and asks for calendar access
# again — once per build, forever. Signing with a named certificate makes the
# requirement name the certificate, and the grant survives rebuilds.
#
# This is NOT an Apple Developer identity. It costs nothing, needs no account,
# and is trusted only on this machine.
#
# Safe to re-run: it stops if the identity already exists.
#
# Then build with it:
#
#     xcodebuild -scheme FocusBoard CODE_SIGN_IDENTITY="FocusBoard Local Signing"
#
# To undo: delete "FocusBoard Local Signing" from Keychain Access.
#
set -euo pipefail

NAME="FocusBoard Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
    echo "already present: $NAME"
    security find-identity -v -p codesigning | grep "$NAME"
    exit 0
fi

# Key material is written to a private temporary directory and deleted on the
# way out, however this script exits. After the import the private key lives in
# the keychain and nowhere else on disk.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tbcert.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

cat > cert.cnf <<EOF
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = $NAME
O  = FocusBoard
[v3]
basicConstraints = critical,CA:true
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout key.pem -out cert.pem -config cert.cnf >/dev/null 2>&1

PASS="$(openssl rand -hex 16)"
openssl pkcs12 -export -out bundle.p12 -inkey key.pem -in cert.pem \
    -name "$NAME" -passout "pass:$PASS" 2>/dev/null

# -T /usr/bin/codesign lets codesign use the key without a keychain prompt on
# every build. Without it each build stops on a dialog.
security import bundle.p12 -k "$KEYCHAIN" -P "$PASS" \
    -T /usr/bin/codesign -T /usr/bin/security

# User-domain trust, so no administrator password is needed. A self-signed
# certificate is not an identity codesign will use until it is trusted for the
# codeSign policy.
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" cert.pem

echo
security find-identity -v -p codesigning | grep "$NAME"
