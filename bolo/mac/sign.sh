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
#   bash sign.sh /path/to/Bolo.app    → prints "stable:<cert sha1>" or "adhoc" on stdout
#   bash sign.sh --check [Bolo.app]   → shows what's in the keychain and how the app is signed
#   bash sign.sh --verify [Bolo.app]  → is it signed with Bolo's certificate, and is its seal intact?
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

# run_fg <label> <command…>: runs the command in the foreground, attached to your terminal, so a
# macOS password box or a terminal password prompt really appears. Its output stays visible.
run_fg() {
  local label="$1" rc
  shift
  if (exec </dev/tty) 2>/dev/null; then "$@" </dev/tty >&2; else "$@" >&2; fi
  rc=$?
  [ $rc -ne 0 ] && log "  ✗ $label failed (exit $rc): see the message above"
  return $rc
}

# The signer and seal of an app. Output is captured first: `codesign … | grep -q` under
# `set -o pipefail` reports failure (exit 141, SIGPIPE) even when grep finds the line,
# which is what made a good Bolo signature look failed and get replaced by an ad-hoc one.
signed_by_bolo() {
  local info
  info="$(codesign -dvv "$1" 2>&1)"
  case "$info" in *"Authority=$IDENTITY"*) return 0 ;; esac
  return 1
}
seal_ok() { codesign --verify --strict "$1" >/dev/null 2>&1; }

sign_with() {  # $1 = identity hash. Works with an untrusted (self-signed) identity too.
  run "codesign" codesign --force --timestamp=none --sign "$1" --identifier "$BUNDLE_ID" \
      --keychain "$KEYCHAIN" "$APP"
}

# Trust Bolo's certificate for CODE SIGNING ONLY, in your user trust settings (the per-user
# domain; we never pass -d, which would be the admin/system domain). macOS asks for your password.
trust_for_codesign() {
  local pem rc
  pem="$(mktemp)"
  if ! security find-certificate -c "$IDENTITY" -p "$KEYCHAIN" > "$pem" 2>/dev/null || [ ! -s "$pem" ]; then
    log "  ✗ couldn't read Bolo's certificate from the keychain"
    rm -f "$pem"; return 1
  fi
  log ""
  log "  🔑 A macOS password box is coming (\"You are making changes to your Certificate Trust Settings\")."
  log "     Enter your Mac login password. This lets Bolo's own certificate sign Bolo:"
  log "     code signing only, for your user only. Nothing else on your Mac trusts it."
  run_fg "security add-trusted-cert (user trust domain, code signing only)" \
      security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$pem"
  rc=$?
  if [ $rc -eq 0 ]; then
    run "security verify-cert (code signing)" security verify-cert -c "$pem" -p codeSign -k "$KEYCHAIN" \
      && log "  ✓ macOS now trusts Bolo's certificate for code signing"
  fi
  rm -f "$pem"
  return $rc
}

verify_app() {  # prints a summary; exit status 0 only when signed by Bolo AND the seal is valid
  local app="$1" ok=0 out
  if signed_by_bolo "$app"; then echo "✓ Signed with '$IDENTITY' (permissions are kept on updates)"
  else
    ok=1
    case "$(codesign -dvv "$app" 2>&1)" in
      *"Signature=adhoc"*) echo "✗ Signed ad-hoc, not with '$IDENTITY' (permissions reset on updates)" ;;
      *) echo "✗ Not signed with '$IDENTITY'" ;;
    esac
  fi
  if out="$(codesign --verify --strict -vvvv "$app" 2>&1)"; then echo "✓ Seal valid: nothing in Bolo.app changed after signing"
  else
    ok=1
    echo "✗ Seal broken: files in Bolo.app changed after it was signed:"
    printf '%s\n' "$out" | sed 's/^/    /'
  fi
  return $ok
}

case "${1:-}" in
  --check)
    APP="${2:-$HOME/Applications/Bolo.app}"
    echo "openssl: $("$OPENSSL" version 2>&1)"
    echo "--- code-signing identities in your login keychain (Bolo's should be listed):"
    security find-identity -p codesigning "$KEYCHAIN" 2>&1
    echo "--- '$IDENTITY' certificate:"
    security find-certificate -c "$IDENTITY" -Z "$KEYCHAIN" 2>&1 | grep -E "hash|labl" || echo "  (none)"
    echo "--- $APP:"
    codesign -dvv "$APP" 2>&1 | grep -E "Identifier|Authority|Signature|TeamIdentifier" || true
    codesign -d -r- "$APP" 2>&1 | grep designated || true
    verify_app "$APP"
    exit 0 ;;
  --verify)
    verify_app "${2:-$HOME/Applications/Bolo.app}"
    exit $? ;;
esac

APP="$1"
# Nothing may be added to the bundle after signing; strip caches and Finder detritus first.
find "$APP" \( -name __pycache__ -o -name '*.pyc' -o -name .DS_Store \) -prune -exec rm -rf {} + 2>/dev/null
xattr -cr "$APP" 2>/dev/null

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
  log "→ Signing with '$IDENTITY' ($HASH)"
  # 1st try: sign directly. codesign can usually use a self-signed identity that macOS lists as
  # CSSMERR_TP_NOT_TRUSTED; trust is only needed on some setups.
  if sign_with "$HASH" && signed_by_bolo "$APP"; then
    :
  else
    log "→ codesign couldn't use the certificate as it is; trusting it for code signing and retrying"
    trust_for_codesign && sign_with "$HASH"
  fi
  if signed_by_bolo "$APP"; then
    log "✓ Signed with '$IDENTITY' (permissions will be kept on future updates)"
    echo "stable:$HASH"
    exit 0
  fi
fi

log "! Using a temporary (ad-hoc) signature: macOS will ask for permissions again after each update."
log "  To see why: bash \"$(cd "$(dirname "$0")" && pwd)/sign.sh\" --check"
run "codesign (ad-hoc)" codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
echo "adhoc"
