#!/usr/bin/env bash
# Makes the Android upload key, once. Every release of the app must be signed
# with it, so keep a copy of the file and its password somewhere safe: without
# them, installed apps cannot be updated.
#
#   tool/make_keystore.sh [output file]     default: ~/mila-upload.jks
#
# Asks for a password, or takes it from MILA_KEYSTORE_PASSWORD. The name in the
# certificate is MILA_KEY_DNAME (default "CN=Mila") and is public.
set -euo pipefail

alias_name=${MILA_KEY_ALIAS:-upload}
out=${1:-$HOME/mila-upload.jks}

command -v keytool >/dev/null || {
  echo "keytool not found: install a Java runtime (JDK 17 or newer)." >&2
  exit 1
}
[ ! -e "$out" ] || {
  echo "$out already exists. It is not overwritten: it may be the only copy." >&2
  exit 1
}

directory=$(cd "$(dirname "$out")" && pwd -P)
repository=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null || true)
if [ -n "$repository" ]; then
  repository=$(cd "$repository" && pwd -P)
  case "$directory/" in
    "$repository"/*)
      echo "Keep the key outside the repository, which is public." >&2
      exit 1
      ;;
  esac
fi
out="$directory/$(basename "$out")"

password=${MILA_KEYSTORE_PASSWORD:-}
if [ -z "$password" ]; then
  read -r -s -p "Password for the keystore (6 characters or more): " password
  echo
  read -r -s -p "Again: " again
  echo
  [ "$password" = "$again" ] || {
    echo "The two did not match." >&2
    exit 1
  }
fi
[ "${#password}" -ge 6 ] || {
  echo "The password needs 6 characters or more." >&2
  exit 1
}

# PKCS12 has one password for the file and the key. It is passed through the
# environment so that it does not show in the process list.
export MILA_NEW_KEY_PASSWORD="$password"
umask 077
keytool -genkeypair -storetype PKCS12 -keystore "$out" -alias "$alias_name" \
  -keyalg RSA -keysize 4096 -validity 10000 \
  -dname "${MILA_KEY_DNAME:-CN=Mila}" \
  -storepass:env MILA_NEW_KEY_PASSWORD -keypass:env MILA_NEW_KEY_PASSWORD

fingerprint=$(keytool -list -v -keystore "$out" -alias "$alias_name" \
  -storepass:env MILA_NEW_KEY_PASSWORD | awk '/SHA256:/ { print $2; exit }')

cat <<EOF

Made $out
Certificate SHA-256, for ANDROID_CERT_SHA256 on the web server (App Links):
  $fingerprint

To build a release on this computer:
  export MILA_KEYSTORE_PATH="$out"
  export MILA_KEYSTORE_PASSWORD=...   # the password you chose
  export MILA_KEY_ALIAS=$alias_name
  export MILA_KEY_PASSWORD=...        # the same password

For GitHub Actions, add these repository secrets:
  ANDROID_KEYSTORE_BASE64      base64 < "$out" | tr -d '\n'
  ANDROID_KEYSTORE_PASSWORD    the password
  ANDROID_KEY_ALIAS            $alias_name
  ANDROID_KEY_PASSWORD         the same password

Back up the file and the password now.
EOF
