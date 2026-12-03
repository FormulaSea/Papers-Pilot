#!/usr/bin/env bash
# Makes the permanent signing key for PaperPilot releases (needs Java's keytool).
# Run ONCE. Keep the .jks file and the password safe forever: without them you
# can never ship an update that installs over the existing app.
set -euo pipefail
OUT=${1:-paperpilot-release.jks}
ALIAS=paperpilot
if [ -e "$OUT" ]; then echo "$OUT already exists — not overwriting."; exit 1; fi
PASS=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32 || true)
keytool -genkeypair -v -storetype PKCS12 -keystore "$OUT" -alias "$ALIAS" \
  -keyalg RSA -keysize 4096 -validity 10000 \
  -storepass "$PASS" -keypass "$PASS" \
  -dname "CN=PaperPilot, OU=PaperPilot, O=PaperPilot, C=TR" >/dev/null 2>&1
echo
echo "Created $OUT. Add these four GitHub secrets (Settings → Secrets and variables → Actions):"
echo
echo "PP_KEYSTORE_BASE64  = (the long text in ${OUT}.base64.txt)"
echo "PP_KEYSTORE_PASSWORD = $PASS"
echo "PP_KEY_PASSWORD      = $PASS"
echo "PP_KEY_ALIAS         = $ALIAS"
base64 < "$OUT" | tr -d '\n' > "${OUT}.base64.txt"
