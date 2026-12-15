#!/bin/bash
# Signs Bolo.app so macOS REMEMBERS the permissions you give it across updates.
#
# macOS ties Microphone / Accessibility / Input Monitoring to the app's signature. An ad-hoc
# signature changes on every build, so permissions were forgotten after each update. Instead we
# create (once) a private, self-signed "Bolo Local Signing" certificate in your login keychain and
# sign every build with it: same certificate → same identity → permissions are kept.
# The certificate can only sign code, never leaves this Mac, and isn't trusted for anything else.
#
# Usage: bash sign.sh /path/to/Bolo.app     → prints "stable:<cert sha1>" or "adhoc"
set -uo pipefail
APP="$1"
IDENTITY="Bolo Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
BUNDLE_ID="com.bolo.dictation"

log() { echo "$@" >&2; }

cert_sha1() {
  security find-certificate -c "$IDENTITY" -Z "$KEYCHAIN" 2>/dev/null | awk '/SHA-1 hash:/ {print $3; exit}'
}

create_identity() {
  log "→ Creating Bolo's private signing certificate (one time)…"
  local d pass
  d="$(mktemp -d)"; chmod 700 "$d"
  cat > "$d/cert.cnf" <<CNF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $IDENTITY
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CNF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$d/cert.cnf" \
      -keyout "$d/key.pem" -out "$d/cert.pem" >/dev/null 2>&1 || { rm -rf "$d"; return 1; }
  pass="$(/usr/bin/openssl rand -hex 16)"
  # macOS's `security` needs the older PKCS#12 encryption; -legacy exists only on OpenSSL 3.
  /usr/bin/openssl pkcs12 -export -legacy -inkey "$d/key.pem" -in "$d/cert.pem" -name "$IDENTITY" \
      -out "$d/id.p12" -passout "pass:$pass" >/dev/null 2>&1 \
  || /usr/bin/openssl pkcs12 -export -inkey "$d/key.pem" -in "$d/cert.pem" -name "$IDENTITY" \
      -out "$d/id.p12" -passout "pass:$pass" >/dev/null 2>&1 || { rm -rf "$d"; return 1; }
  # -T: let codesign use the key without asking each time
  security import "$d/id.p12" -k "$KEYCHAIN" -f pkcs12 -P "$pass" -T /usr/bin/codesign >/dev/null 2>&1
  local rc=$?
  rm -rf "$d"   # the private key now lives only in your keychain
  return $rc
}

sign_stable() {
  codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" --keychain "$KEYCHAIN" "$APP" >/dev/null 2>&1
}

if [ -z "$(cert_sha1)" ]; then create_identity || log "  (couldn't create the certificate)"; fi
if [ -n "$(cert_sha1)" ]; then
  if ! sign_stable; then
    # Some macOS versions only sign with a certificate trusted for code signing.
    # Trust it for code signing only, for your user only (macOS may ask for your password).
    log "→ Allowing Bolo's certificate to sign code (macOS may ask for your password)…"
    pem="$(mktemp)"; security find-certificate -c "$IDENTITY" -p "$KEYCHAIN" > "$pem" 2>/dev/null
    security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$pem" >/dev/null 2>&1
    rm -f "$pem"
    sign_stable || true
  fi
  if codesign -dvv "$APP" 2>&1 | grep -q "Authority=$IDENTITY"; then
    log "✓ Signed with '$IDENTITY' (permissions will be kept on future updates)"
    echo "stable:$(cert_sha1)"
    exit 0
  fi
fi

log "! Using a temporary (ad-hoc) signature: macOS will ask for permissions again after each update."
codesign --force --sign - --identifier "$BUNDLE_ID" "$APP" >/dev/null 2>&1
echo "adhoc"
