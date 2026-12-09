#!/bin/sh
# Build WeHelp for release, check it, and upload it to App Store Connect
# for TestFlight.
#
#   ios/testflight.sh        (or: make ios-testflight)
#
# Needs:
#   - Xcode and xcodegen;
#   - an App Store Connect API key (App Manager is enough) saved as
#     ~/.appstoreconnect/private_keys/AuthKey_<key id>.p8, mode 600;
#   - its IDs in the environment, or in ~/.appstoreconnect/asc.env:
#       ASC_KEY_ID=<key id>
#       ASC_ISSUER_ID=<issuer id>
#
# Before uploading, it runs scripts/check-ios-release.sh on the archived app.
# The build number is the UTC date and time (yyyymmdd.hhmm), so every upload
# is higher than the last without editing project.yml.
set -eu

if [ -f "$HOME/.appstoreconnect/asc.env" ]; then
  . "$HOME/.appstoreconnect/asc.env"
fi
: "${ASC_KEY_ID:?set ASC_KEY_ID or put it in ~/.appstoreconnect/asc.env}"
: "${ASC_ISSUER_ID:?set ASC_ISSUER_ID or put it in ~/.appstoreconnect/asc.env}"
key="$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8"
[ -f "$key" ] || { echo "no API key at $key" >&2; exit 1; }

cd "$(dirname "$0")"
build=$(date -u +%Y%m%d.%H%M)
out=$(mktemp -d)
auth="-allowProvisioningUpdates -authenticationKeyPath $key -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID"

echo "WeHelp build $build -> $out"
xcodegen generate --quiet
# shellcheck disable=SC2086
xcodebuild -project WeHelp.xcodeproj -scheme WeHelp -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$out/WeHelp.xcarchive" \
  CURRENT_PROJECT_VERSION="$build" $auth archive > "$out/archive.log" 2>&1 \
  || { grep -E 'error:' "$out/archive.log" >&2; echo "archive failed, see $out/archive.log" >&2; exit 1; }
../scripts/check-ios-release.sh "$out/WeHelp.xcarchive/Products/Applications/WeHelp.app" WeHelp.xcodeproj
# shellcheck disable=SC2086
xcodebuild -exportArchive -archivePath "$out/WeHelp.xcarchive" \
  -exportOptionsPlist ExportOptions.plist -exportPath "$out/export" $auth \
  > "$out/upload.log" 2>&1 \
  || { grep -E 'error' "$out/upload.log" >&2; echo "upload failed, see $out/upload.log" >&2; exit 1; }
echo "Uploaded build $build. It shows in TestFlight once Apple has processed it."
