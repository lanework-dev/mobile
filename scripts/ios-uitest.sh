#!/usr/bin/env bash
# Runs the XCUITest smoke tests (ios/UITests) against the in-process mock desktop on the
# iOS Simulator. Needs ios/Lanework.xcodeproj (mise run ios:gen). No signing, no network
# beyond the simulator's loopback. Result bundle: ios/.build/uitest.xcresult.
# Simulator: see scripts/ios-destination.sh.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/ios-destination.sh
source "$root/scripts/ios-destination.sh"
destination="$(sim_destination)" || exit 2

cd "$root/ios"
mkdir -p .build
rm -rf .build/uitest.xcresult
started=$SECONDS
xcodebuild test -project Lanework.xcodeproj -scheme LaneworkUITests -configuration Dev \
  -destination "$destination" -derivedDataPath .build/UITestDerivedData \
  -resultBundlePath .build/uitest.xcresult \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
status=$?
echo "ui tests: exit ${status} after $((SECONDS - started))s"
exit $status
