#!/usr/bin/env bash
# Builds a signed iOS app and uploads it to TestFlight. Runs on macOS.
#
#   tool/release_ios.sh prod|staging <version> <build number>
#
# Needs config/<env>.json and, in the environment:
#   IOS_DISTRIBUTION_P12_BASE64      Apple Distribution certificate and its key
#   IOS_DISTRIBUTION_P12_PASSWORD
#   IOS_PROVISIONING_PROFILE_BASE64  App Store profile; its bundle id is used
#   APPSTORE_CONNECT_KEY_ID, APPSTORE_CONNECT_ISSUER_ID, APPSTORE_CONNECT_KEY_P8
#
# Written for the bash of macOS, which is old (3.2).
set -euo pipefail
cd "$(dirname "$0")/.."

flavor=${1:?prod or staging}
version=${2:?version such as 1.2.3}
number=${3:?build number}

fail() {
  echo "::error::$*" >&2
  exit 1
}
[ -f "config/$flavor.json" ] || fail "config/$flavor.json is missing."
for variable in IOS_DISTRIBUTION_P12_BASE64 IOS_DISTRIBUTION_P12_PASSWORD \
  IOS_PROVISIONING_PROFILE_BASE64 APPSTORE_CONNECT_KEY_ID \
  APPSTORE_CONNECT_ISSUER_ID APPSTORE_CONNECT_KEY_P8; do
  [ -n "$(printenv "$variable" || true)" ] || fail "$variable is not set."
done

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/mila-ios.XXXXXX")
keychain=$work/signing.keychain-db
keychains=$(security list-keychains -d user | tr -d '"')
api_key=$HOME/.appstoreconnect/private_keys/AuthKey_$APPSTORE_CONNECT_KEY_ID.p8
installed=
cleanup() {
  # shellcheck disable=SC2086 # one argument per keychain
  security list-keychains -d user -s $keychains || true
  security delete-keychain "$keychain" 2>/dev/null || true
  rm -rf "$work" "$api_key" ios/Flutter/Local.xcconfig
  [ -z "$installed" ] || rm -f "$HOME/Library/MobileDevice/Provisioning Profiles/$installed" \
    "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/$installed"
}
trap cleanup EXIT

# The certificate, in a keychain that lasts as long as this build.
keychain_password=$(uuidgen)
printf '%s' "$IOS_DISTRIBUTION_P12_BASE64" | base64 --decode > "$work/distribution.p12"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$work/distribution.p12" -k "$keychain" -f pkcs12 \
  -P "$IOS_DISTRIBUTION_P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" > /dev/null
# shellcheck disable=SC2086
security list-keychains -d user -s "$keychain" $keychains

# The provisioning profile says the team and the bundle id.
printf '%s' "$IOS_PROVISIONING_PROFILE_BASE64" | base64 --decode > "$work/app.mobileprovision"
security cms -D -i "$work/app.mobileprovision" > "$work/profile.plist"
profile() { /usr/libexec/PlistBuddy -c "Print :$1" "$work/profile.plist"; }
uuid=$(profile UUID)
profile_name=$(profile Name)
team=$(profile TeamIdentifier:0)
app_id=$(profile Entitlements:application-identifier)
bundle=${app_id#*.}
case "$bundle" in *'*'*) fail "The profile must be for one app id, not a wildcard." ;; esac
for entitlement in aps-environment com.apple.developer.associated-domains; do
  profile "Entitlements:$entitlement" > /dev/null 2>&1 ||
    fail "The profile lacks $entitlement: enable Push Notifications and Associated Domains for $bundle, then make a new profile."
done
installed=$uuid.mobileprovision
for directory in "$HOME/Library/MobileDevice/Provisioning Profiles" \
  "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
  mkdir -p "$directory"
  cp "$work/app.mobileprovision" "$directory/$installed"
done

link_host=$(jq -r '.LINK_HOST // ""' "config/$flavor.json")
{
  echo "MILA_BUNDLE_ID = $bundle"
  [ -z "$link_host" ] || echo "LINK_HOST = $link_host"
  echo "CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements"
  echo "CODE_SIGN_STYLE = Manual"
  echo "DEVELOPMENT_TEAM = $team"
  echo "PROVISIONING_PROFILE_SPECIFIER = $profile_name"
  echo "CODE_SIGN_IDENTITY = Apple Distribution"
  echo "CODE_SIGN_IDENTITY[sdk=iphoneos*] = Apple Distribution"
} > ios/Flutter/Local.xcconfig

escaped_name=$(printf '%s' "$profile_name" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
cat > "$work/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key>
  <dict><key>$bundle</key><string>$escaped_name</string></dict>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

rm -rf build/ios/ipa
flutter build ipa --release \
  --dart-define-from-file="config/$flavor.json" \
  --build-name="$version" --build-number="$number" \
  --obfuscate --split-debug-info=build/symbols/ios \
  --export-options-plist="$work/ExportOptions.plist"

ipa=$(find build/ios/ipa -name '*.ipa' -print -quit)
[ -n "$ipa" ] || fail "No .ipa was produced."
mkdir -p "$(dirname "$api_key")"
(umask 077 && printf '%s\n' "$APPSTORE_CONNECT_KEY_P8" > "$api_key")
xcrun altool --upload-app --type ios --file "$ipa" \
  --apiKey "$APPSTORE_CONNECT_KEY_ID" --apiIssuer "$APPSTORE_CONNECT_ISSUER_ID"
echo "Uploaded $version ($number) of $bundle to App Store Connect."
