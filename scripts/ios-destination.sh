#!/usr/bin/env bash
# Prints the xcodebuild -destination for the iOS Simulator. Sourced by the test scripts.
#
# Pick the simulator with one of these (first set wins):
#   LANEWORK_SIM_ID    a simulator UDID (xcrun simctl list devices)
#   LANEWORK_SIM_NAME  a device name such as "iPhone 16"; the newest matching runtime is used
# With neither set, a local run falls back to the maintainer's simulator below. CI (CI is
# set) never falls back: it must pick a simulator by name, so no UDID sits in the workflow.

readonly LOCAL_DEFAULT_SIM_ID="A9872AEB-81E3-4C9B-8E29-33E9BB5B5D1D"

sim_destination() {
  if [[ -n "${LANEWORK_SIM_ID:-}" ]]; then
    echo "platform=iOS Simulator,id=${LANEWORK_SIM_ID}"
  elif [[ -n "${LANEWORK_SIM_NAME:-}" ]]; then
    echo "platform=iOS Simulator,name=${LANEWORK_SIM_NAME},OS=latest"
  elif [[ -n "${CI:-}" ]]; then
    echo "set LANEWORK_SIM_NAME (for example \"iPhone 16\") when running in CI" >&2
    return 1
  else
    echo "platform=iOS Simulator,id=${LOCAL_DEFAULT_SIM_ID}"
  fi
}
