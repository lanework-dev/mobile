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
# A hung run is killed after LANEWORK_UITEST_TIMEOUT seconds (default 1080); macOS has no `timeout`.
limit="${LANEWORK_UITEST_TIMEOUT:-1080}"
xcodebuild test -project Lanework.xcodeproj -scheme LaneworkUITests -configuration Dev \
  -destination "$destination" -derivedDataPath .build/UITestDerivedData \
  -resultBundlePath .build/uitest.xcresult \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO &
pid=$!
hung=0
while kill -0 "$pid" 2>/dev/null; do
  if ((SECONDS - started >= limit)); then
    hung=1
    pkill -9 -P "$pid" 2>/dev/null
    kill -9 "$pid" 2>/dev/null
    break
  fi
  sleep 5
done
wait "$pid" 2>/dev/null
status=$?
if [[ $hung -eq 1 ]]; then
  echo "ui tests: HUNG, killed after ${limit}s" >&2
  status=124
fi
echo "ui tests: exit ${status} after $((SECONDS - started))s"
exit $status
