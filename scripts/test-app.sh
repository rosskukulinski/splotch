#!/usr/bin/env bash
# Builds the app and runs its unit tests (AppTests/) on an iPad simulator.
# Expects a generated Splotch.xcodeproj; `make test-app` takes care of that.
#
# Uses a booted iPad if there is one, otherwise any installed iPad whose iOS version
# this Xcode supports. Set SIMULATOR_ID to choose one yourself. Extra arguments go to
# the test run, e.g. `scripts/test-app.sh -test-iterations 10`.
set -euo pipefail

cd "$(dirname "$0")/.."

pick_ipad() {
  local sdk
  sdk="$(xcrun --sdk iphonesimulator --show-sdk-version)"
  xcrun simctl list devices available --json | jq -r --arg sdk "$sdk" '
    def version: split(".") | map(tonumber) | .[0:2];
    [ .devices | to_entries[]
      | select(.key | contains("SimRuntime.iOS-"))
      | (.key | sub(".*SimRuntime.iOS-"; "") | gsub("-"; ".") | version) as $os
      | select($os >= [17, 0] and $os <= ($sdk | version))
      | .value[]
      | select(.name | startswith("iPad"))
      | { udid, name, os: $os, booted: (.state == "Booted") } ]
    | sort_by(.booted, .os, .name) | last // empty
    | "\(.udid) \(.name), iOS \(.os | join("."))"'
}

if [ -z "${SIMULATOR_ID:-}" ]; then
  choice="$(pick_ipad)"
  if [ -z "$choice" ]; then
    echo "No usable iPad simulator. Add one in Xcode > Settings > Components." >&2
    exit 1
  fi
  SIMULATOR_ID="${choice%% *}"
  echo "Testing on ${choice#* }"
fi

common=(-project Splotch.xcodeproj -scheme Splotch
  -destination "platform=iOS Simulator,id=$SIMULATOR_ID" CODE_SIGNING_ALLOWED=NO)

# A simulator's first boot takes minutes on a fresh CI machine, so start it now and
# build meanwhile. Does nothing if it's already booted.
xcrun simctl bootstatus "$SIMULATOR_ID" -b &
boot=$!

xcodebuild build-for-testing -quiet "${common[@]}"
wait "$boot"
# Not quiet, so the log shows which tests ran.
xcodebuild test-without-building "${common[@]}" \
  -parallel-testing-enabled NO -collect-test-diagnostics never "$@"
