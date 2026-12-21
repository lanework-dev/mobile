#!/usr/bin/env bash
# Archives the Release build and exports it for TestFlight.
# Without --upload it only exports an .ipa under .agents/artifacts/testflight/.
# With --upload, xcodebuild sends the build to App Store Connect.
# Signing is automatic with the account signed in to Xcode; no API key.
# The team comes from DEVELOPMENT_TEAM in the git-ignored ios/Config/Local.xcconfig,
# or from LANEWORK_TEAM in the environment. It is never written to a tracked file.
# Usage: scripts/testflight.sh [--upload] [--allow-dirty]
set -euo pipefail
cd "$(dirname "$0")/.."

readonly RELEASE_BUNDLE_ID="dev.lanework.mobile"

upload=false
allow_dirty=false
for arg in "$@"; do
  case "$arg" in
    --upload) upload=true ;;
    --allow-dirty) allow_dirty=true ;;
    *) echo "unknown option: $arg (use --upload, --allow-dirty)" >&2; exit 2 ;;
  esac
done

if ! $allow_dirty && [[ -n "$(git status --porcelain)" ]]; then
  echo "working tree is not clean: commit or stash first, or pass --allow-dirty" >&2
  exit 1
fi

# Local.xcconfig may override LANEWORK_APP_BUNDLE_ID with a device-only id. The Release
# build must not pick that up, so the id is forced on the command line below.
if [[ ! -d ios/Lanework.xcodeproj ]]; then
  echo "ios/Lanework.xcodeproj is missing: run 'mise run ios:gen' first" >&2
  exit 1
fi
settings=$(cd ios && xcodebuild -project Lanework.xcodeproj -target Lanework -configuration Release \
  PRODUCT_BUNDLE_IDENTIFIER="$RELEASE_BUNDLE_ID" -showBuildSettings 2>/dev/null)
setting() { awk -F' = ' -v key="$1" '$1 ~ "^ +"key"$" { print $2; exit }' <<<"$settings"; }

bundle=$(setting PRODUCT_BUNDLE_IDENTIFIER)
if [[ "$bundle" != "$RELEASE_BUNDLE_ID" ]]; then
  echo "Release bundle id must resolve to $RELEASE_BUNDLE_ID (got '$bundle')" >&2
  exit 1
fi

team="${LANEWORK_TEAM:-$(setting DEVELOPMENT_TEAM)}"
if [[ -z "$team" ]]; then
  echo "no signing team: set DEVELOPMENT_TEAM in ios/Config/Local.xcconfig or LANEWORK_TEAM in the environment" >&2
  exit 1
fi

build_number=$(git rev-list --count HEAD)
out=".agents/artifacts/testflight"
archive="$PWD/$out/Lanework-$build_number.xcarchive"
export_dir="$PWD/$out/export-$build_number"
options="$PWD/$out/ExportOptions.plist"
mkdir -p "$out"

if [[ -d "$archive" ]]; then
  echo "build $build_number is already archived at $out/Lanework-$build_number.xcarchive; it will be replaced." >&2
  echo "App Store Connect rejects a build number it has already received: make a new commit for a new upload." >&2
  rm -rf "$archive"
fi

echo "Archiving Lanework build $build_number as $bundle"
(cd ios && xcodebuild archive \
  -project Lanework.xcodeproj -scheme Lanework -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" \
  PRODUCT_BUNDLE_IDENTIFIER="$RELEASE_BUNDLE_ID" \
  CURRENT_PROJECT_VERSION="$build_number" \
  DEVELOPMENT_TEAM="$team" \
  -allowProvisioningUpdates -quiet)

destination=export
$upload && destination=upload
cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>$destination</string>
	<key>teamID</key>
	<string>$team</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" \
  -exportPath "$export_dir" -allowProvisioningUpdates -quiet

if $upload; then
  echo "Uploaded build $build_number. It shows in App Store Connect > TestFlight after processing (10 to 30 minutes)."
else
  echo "Exported $out/export-$build_number/ (build $build_number). Nothing was uploaded."
  echo "To upload: mise run testflight:upload"
fi
