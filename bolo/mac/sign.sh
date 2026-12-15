#!/bin/bash
# Signs Bolo.app so macOS REMEMBERS the permissions you give it across updates.
#
# macOS ties Microphone / Accessibility / Input Monitoring to the app's signature. An ad-hoc
# signature changes on every build, so permissions were forgotten after each update. Instead we
# create (once) a private, self-signed "Bolo Local Signing" certificate in your login keychain and
# sign every build with it: same certificate → same identity → permissions are kept.
# The certificate can only sign code, never leaves this Mac, and isn't trusted for anything else.
#
# Usage:
#   bash sign.sh /path/to/Bolo.app   → prints "stable:<cert sha1>" or "adhoc" on stdout
#   bash sign.sh --check [Bolo.app]  → shows what's in the keychain and how the app is signed
#
# Every step's real error is printed (on stderr) when it fails, so a fallback to ad-hoc is explained.
set -uo pipefail
IDENTITY="Bolo Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
BUNDLE_ID="com.bolo.dictation"
OPENSSL=/usr/bin/openssl   # LibreSSL on macOS; every option used below exists in LibreSSL 3.x and OpenSSL 3

log() { echo "$@" >&2; }

# run <label> <command…>: runs the command; if it fails, prints the label and the command's own output.
run() {
  local label="$1" out rc
  shift
  out="$("$@" 2>&1)"
  rc=$?
  if [ $rc -ne 0 ]; then
    log "  ✗ $label failed (exit $rc):"
    if [ -n "$out" ]; then printf '%s\n' "$out" | sed 's/^/      /' >&2; fi
  fi
  return $rc
}

# The SHA-1 of a code-signing identity (certificate + private key) named "Bolo Local Signing".
# Without -v, find-identity also lists identities macOS doesn't trust yet; codesign can still use them.
identity_hash() {
  security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null \
    | awk -v n="\"$IDENTITY\"" 'index($0, n) && length($2) == 40 && $2 ~ /^[0-9A-F]+$/ {print $2; exit}'
}

cert_exists() { security find-certificate -c "$IDENTITY" "$KEYCHAIN" >/dev/null 2>&1; }

create_identity() {
  log "→ Creating Bolo's private signing certificate (one time)…"
  log "  using $("$OPENSSL" version 2>&1)"
  local d rc
  d="$(mktemp -d)" || return 1
  chmod 700 "$d"
  make_and_import "$d"
  rc=$?
  rm -rf "$d"   # the private key now lives only in your keychain
  return $rc
}

make_and_import() {
  local d="$1" pass rc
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
  run "openssl req (make certificate)" "$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
      -config "$d/cert.cnf" -keyout "$d/key.pem" -out "$d/cert.pem" || return 1
  pass="$("$OPENSSL" rand -hex 16)" || { log "  ✗ openssl rand failed"; return 1; }
  # Triple-DES + SHA-1 MAC: the PKCS#12 flavour macOS's `security` reads. Spelled out because
  # OpenSSL 3's default (AES + PBKDF2) is rejected with "MAC verification failed".
  run "openssl pkcs12 (package key + certificate)" "$OPENSSL" pkcs12 -export \
      -inkey "$d/key.pem" -in "$d/cert.pem" -name "$IDENTITY" \
      -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
      -out "$d/id.p12" -passout "pass:$pass" || return 1
  # -T: let codesign use the key (macOS may still ask once: click "Always Allow")
  if run "security import (add to login keychain)" security import "$d/id.p12" -k "$KEYCHAIN" \
        -f pkcs12 -P "$pass" -T /usr/bin/codesign; then
    log "  ✓ certificate added to your login keychain"
    return 0
  fi
  # Fallback: import the certificate and the key as two plain files.
  log "  → trying to import the certificate and key separately…"
  run "openssl rsa (key format)" "$OPENSSL" rsa -in "$d/key.pem" -out "$d/key.rsa.pem" || return 1
  run "security import (certificate)" security import "$d/cert.pem" -k "$KEYCHAIN" -t cert -f x509 || return 1
  run "security import (private key)" security import "$d/key.rsa.pem" -k "$KEYCHAIN" -t priv -f openssl \
      -T /usr/bin/codesign
  rc=$?
  [ $rc -eq 0 ] && log "  ✓ certificate added to your login keychain"
  return $rc
}

sign_with() {  # $1 = identity hash
  run "codesign" codesign --force --sign "$1" --identifier "$BUNDLE_ID" --keychain "$KEYCHAIN" "$APP"
}

if [ "${1:-}" = "--check" ]; then
  APP="${2:-$HOME/Applications/Bolo.app}"
  echo "openssl: $("$OPENSSL" version 2>&1)"
  echo "--- code-signing identities in your login keychain (Bolo's should be listed):"
  security find-identity -p codesigning "$KEYCHAIN" 2>&1
  echo "--- '$IDENTITY' certificate:"
  security find-certificate -c "$IDENTITY" -Z "$KEYCHAIN" 2>&1 | grep -E "hash|labl" || echo "  (none)"
  echo "--- $APP:"
  codesign -dvv "$APP" 2>&1 | grep -E "Identifier|Authority|Signature|TeamIdentifier"
  codesign -d -r- "$APP" 2>&1 | grep designated || true
  codesign --verify --strict "$APP" 2>&1 && echo "seal: valid"
  exit 0
fi

APP="$1"
HASH="$(identity_hash)"
if [ -z "$HASH" ]; then
  if cert_exists; then
    # A certificate without its private key (e.g. an earlier attempt half-finished): start clean.
    log "→ Found Bolo's certificate without its key; recreating it"
    while cert_exists; do
      run "security delete-certificate" security delete-certificate -c "$IDENTITY" "$KEYCHAIN" || break
    done
  fi
  create_identity || log "  (couldn't create the certificate: see the error above)"
  HASH="$(identity_hash)"
  if [ -z "$HASH" ] && cert_exists; then
    log "  ✗ the certificate is in the keychain, but macOS doesn't list it as a code-signing identity."
    log "    Details:"; security find-identity -p codesigning "$KEYCHAIN" 2>&1 | sed 's/^/      /' >&2
  fi
fi

if [ -n "$HASH" ]; then
  log "→ Signing with '$IDENTITY' (macOS may ask to use the key: enter your login password, click Always Allow)"
  if ! sign_with "$HASH"; then
    # Some macOS versions only sign with a certificate trusted for code signing.
    # Trust it for code signing only, for your user only (macOS asks for your password).
    log "→ Allowing Bolo's certificate to sign code (macOS will ask for your password)…"
    pem="$(mktemp)"
    security find-certificate -c "$IDENTITY" -p "$KEYCHAIN" > "$pem" 2>/dev/null
    run "security add-trusted-cert" security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$pem"
    rm -f "$pem"
    sign_with "$HASH"
  fi
  if codesign -dvv "$APP" 2>&1 | grep -q "Authority=$IDENTITY"; then
    log "✓ Signed with '$IDENTITY' (permissions will be kept on future updates)"
    echo "stable:$HASH"
    exit 0
  fi
fi

log "! Using a temporary (ad-hoc) signature: macOS will ask for permissions again after each update."
log "  To see why: bash \"$(cd "$(dirname "$0")" && pwd)/sign.sh\" --check"
run "codesign (ad-hoc)" codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
echo "adhoc"
