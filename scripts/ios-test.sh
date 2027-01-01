#!/usr/bin/env bash
# Runs the tests of every local Swift package on the iOS Simulator, one scheme per package,
# and prints each package's result and the total duration. A package without tests is
# skipped, not failed. Logs go to ios/.build/test-logs/<Package>.log.
# Usage: scripts/ios-test.sh [Package ...]   (default: all six)
# Simulator: see scripts/ios-destination.sh.
# Each package has a time limit (LANEWORK_PACKAGE_TIMEOUT seconds, default 900). A package that runs
# past it is killed and reported as HUNG with the end of its log, and the others still run.
set -uo pipefail

# Prints each Swift Testing test that has a "started" line and no "passed", "failed after" or
# "skipped" line. Tests run in parallel, so the last line of a log does not name the hung one.
unfinished_tests() {
  awk '
    # Zero-width characters may stand before the mark. "Test run" and "Test case" lines are no test
    # of their own, and a test with arguments ends as "name with 3 test cases passed after".
    /◇ Test (run|case) / { next }
    /◇ Test .* started\.?$/ { n = $0; sub(/^.*◇ Test /, "", n); sub(/ started\.?$/, "", n); started[n] = 1; order[++count] = n }
    /✔ Test .* passed after / { n = $0; sub(/^.*✔ Test /, "", n); sub(/( with [0-9]+ test cases?)? passed after .*$/, "", n); ended[n] = 1 }
    /✘ Test .* failed after / { n = $0; sub(/^.*✘ Test /, "", n); sub(/( with [0-9]+ test cases?)? failed after .*$/, "", n); ended[n] = 1 }
    /↪ Test .* skipped/ { n = $0; sub(/^.*↪ Test /, "", n); sub(/ skipped.*$/, "", n); ended[n] = 1 }
    /➜ Test .* skipped/ { n = $0; sub(/^.*➜ Test /, "", n); sub(/ skipped.*$/, "", n); ended[n] = 1 }
    END { for (i = 1; i <= count; i++) if (!(order[i] in ended)) print "  " order[i]; }
  ' "$1"
}
if [[ "${1:-}" == "--unfinished" ]]; then unfinished_tests "$2"; exit 0; fi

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

limit="${LANEWORK_PACKAGE_TIMEOUT:-900}"

# Stops a process and everything under it. macOS has no `timeout`, so the limit is a watch loop.
kill_tree() {
  local pid="$1" child
  for child in $(pgrep -P "$pid" 2>/dev/null); do kill_tree "$child"; done
  kill -9 "$pid" 2>/dev/null
}

# Tests run one at a time. Swift Testing starts them all at once on the one main actor, and on a small
# CI machine they used up each other's wait limits. xcodebuild hands TEST_RUNNER_* variables to the
# test process without the prefix. The width variable is experimental in Swift Testing (a width of 1
# means no parallel running), so if it stops working the tests just run in parallel again.
export TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1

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
  (cd "$dir" && exec xcodebuild test -scheme "$package" -destination "$destination" \
    -derivedDataPath "$derived") >"$log" 2>&1 &
  pid=$!
  hung=0
  while kill -0 "$pid" 2>/dev/null; do
    if ((SECONDS - started >= limit)); then
      hung=1
      kill_tree "$pid"
      break
    fi
    sleep 5
  done
  wait "$pid" 2>/dev/null
  status=$?
  took=$((SECONDS - started))
  if [[ $hung -eq 1 ]]; then
    failed=$((failed + 1))
    summary+=("HUNG     $package (killed after ${took}s, limit ${limit}s) see $log")
    echo "-- $package hung; the last lines of its log:"
    tail -n 40 "$log"
    echo "-- tests that started and never passed, failed or were skipped:"
    unfinished_tests "$log"
    continue
  fi
  if [[ $status -ne 0 ]] && grep -qE "not currently configured for the test action|no test bundles" "$log"; then
    summary+=("skipped  $package (no test target in the scheme)")
    continue
  fi
  # The Swift Testing summary line, for example "Test run with 42 tests in 5 suites passed".
  detail="$(grep -E "Test run with [0-9]+ tests?" "$log" | tail -n 1 | sed 's/^[^T]*//')"
  # A crash makes xcodebuild restart the run, and the restart can print "0 tests passed": never a pass.
  if [[ $status -eq 0 ]] && grep -qE "Restarting after unexpected exit|Fatal error:" "$log"; then
    status=1
  fi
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
