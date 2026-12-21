#!/usr/bin/env bash
# Runs the tests of every local Swift package on the iOS Simulator, one scheme per package,
# and prints each package's result and the total duration. A package without tests is
# skipped, not failed. Logs go to ios/.build/test-logs/<Package>.log.
# Usage: scripts/ios-test.sh [Package ...]   (default: all six)
# Simulator: see scripts/ios-destination.sh.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/ios-destination.sh
source "$root/scripts/ios-destination.sh"
destination="$(sim_destination)" || exit 2

cd "$root/ios"
derived="$PWD/.build/TestDerivedData"
logs="$PWD/.build/test-logs"
mkdir -p "$logs"

packages=(LaneworkProtocol LaneworkTransport LaneworkPairing LaneworkStore LaneworkFeatures LaneworkDesign)
[[ $# -gt 0 ]] && packages=("$@")

summary=()
failed=0
echo "destination: $destination"
for package in "${packages[@]}"; do
  dir="Packages/$package"
  log="$logs/$package.log"
  if ! find "$dir/Tests" -name '*.swift' -print -quit 2>/dev/null | grep -q .; then
    summary+=("skipped  $package (no tests)")
    continue
  fi
  echo "== $package"
  started=$SECONDS
  (cd "$dir" && xcodebuild test -scheme "$package" -destination "$destination" \
    -derivedDataPath "$derived") >"$log" 2>&1
  status=$?
  took=$((SECONDS - started))
  if [[ $status -ne 0 ]] && grep -qE "not currently configured for the test action|no test bundles" "$log"; then
    summary+=("skipped  $package (no test target in the scheme)")
    continue
  fi
  # The Swift Testing summary line, for example "Test run with 42 tests in 5 suites passed".
  detail="$(grep -E "Test run with [0-9]+ tests?" "$log" | tail -n 1 | sed 's/^[^T]*//')"
  if [[ $status -eq 0 ]]; then
    summary+=("passed   $package (${took}s) ${detail}")
  else
    failed=$((failed + 1))
    summary+=("FAILED   $package (${took}s) see $log")
    grep -E "error:|✘|Testing failed|\*\* TEST FAILED" "$log" | head -n 15
  fi
done

echo
echo "== Result"
printf '%s\n' "${summary[@]}"
echo "total: ${SECONDS}s"
[[ $failed -eq 0 ]]
